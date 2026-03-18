// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

import {IDisputeClient} from "./interfaces/IDisputeClient.sol";
import {IProvenanceDispute} from "./interfaces/IProvenanceDispute.sol";

/// @notice Adjudication hub used by the provenance/anti-flak system.
/// @dev This is a minimal on-chain commit-reveal jury implementation. Randomness is pseudo-random
///      (block.prevrandao) to keep local testing simple; production should swap in VRF.
contract ProvenanceDispute is IProvenanceDispute, Ownable2Step, ReentrancyGuard {
    enum DisputeStatus {
        None,
        Open,
        Committing,
        Revealing,
        Finalized,
        Cancelled
    }

    struct Dispute {
        DisputeRef ref;
        address challenger;
        string evidenceCid;
        uint256 challengerStake;
        uint256 targetStakeAtOpen;
        uint64 openedAt;
        DisputeStatus status;
        address[] jurors;
        uint64 commitDeadline;
        uint64 revealDeadline;
        uint16 votesForUpheld;
        uint16 votesForRejected;
    }

    struct JurorInfo {
        uint256 staked;
        bool verified;
        bool active;
    }

    uint256 public nextDisputeId = 1;

    // Config
    uint256 public minChallengerStake = 0.005 ether;
    uint256 public jurorStakeRequired = 0.02 ether;
    uint8 public jurySize = 5;
    uint64 public commitWindow = 1 days;
    uint64 public revealWindow = 1 days;
    uint16 public jurorRewardBps = 1500; // 15% of slashed stake

    mapping(uint256 => Dispute) public disputes;
    mapping(address => JurorInfo) public jurors;
    address[] private jurorPool;

    mapping(address => bool) public allowedClients;

    // disputeId => juror => commitment
    mapping(uint256 => mapping(address => bytes32)) public voteCommitments;
    // disputeId => juror => revealed?
    mapping(uint256 => mapping(address => bool)) public voteRevealed;

    event JurorStaked(address indexed juror, uint256 amount, bool verified);
    event JurorUnstaked(address indexed juror, uint256 amount);
    event JurorVerified(address indexed juror, bool verified);

    event DisputeOpened(
        uint256 indexed disputeId,
        ChallengeType indexed challengeType,
        address indexed challenger,
        address targetContract,
        bytes32 targetId,
        address targetAccount,
        uint256 challengerStake,
        string evidenceCid
    );
    event JurySelected(uint256 indexed disputeId, address[] jurors);
    event VoteCommitted(uint256 indexed disputeId, address indexed juror, bytes32 commitment);
    event VoteRevealed(uint256 indexed disputeId, address indexed juror, bool uphold);
    event DisputeFinalized(
        uint256 indexed disputeId,
        bool upheld,
        address winner,
        address loser,
        uint256 slashedAmount
    );

    error BadStatus();
    error NotJuror();
    error DeadlinePassed();
    error DeadlineNotReached();
    error AlreadyCommitted();
    error AlreadyRevealed();
    error InvalidReveal();
    error NotAllowedClient();

    constructor(address initialOwner) Ownable(initialOwner) {}

    // -------------------------
    // Juror pool management
    // -------------------------

    function setConfig(
        uint256 _minChallengerStake,
        uint256 _jurorStakeRequired,
        uint8 _jurySize,
        uint64 _commitWindow,
        uint64 _revealWindow,
        uint16 _jurorRewardBps
    ) external onlyOwner {
        require(_jurySize > 0, "jurySize=0");
        require(_jurorRewardBps <= 10_000, "bps>100%");
        minChallengerStake = _minChallengerStake;
        jurorStakeRequired = _jurorStakeRequired;
        jurySize = _jurySize;
        commitWindow = _commitWindow;
        revealWindow = _revealWindow;
        jurorRewardBps = _jurorRewardBps;
    }

    function setAllowedClient(address client, bool allowed) external onlyOwner {
        allowedClients[client] = allowed;
    }

    function stakeAsJuror(bool verified) external payable nonReentrant {
        require(msg.value > 0, "stake=0");
        JurorInfo storage info = jurors[msg.sender];
        info.staked += msg.value;
        info.verified = verified;
        if (!info.active && info.staked >= jurorStakeRequired) {
            info.active = true;
            jurorPool.push(msg.sender);
        }
        emit JurorStaked(msg.sender, msg.value, info.verified);
    }

    function setJurorVerified(address juror, bool verified) external onlyOwner {
        JurorInfo storage info = jurors[juror];
        info.verified = verified;
        emit JurorVerified(juror, verified);
    }

    function unstakeJuror(uint256 amount) external nonReentrant {
        JurorInfo storage info = jurors[msg.sender];
        require(amount > 0 && amount <= info.staked, "bad amount");
        info.staked -= amount;
        if (info.staked < jurorStakeRequired) {
            info.active = false;
        }
        (bool ok, ) = msg.sender.call{value: amount}("");
        require(ok, "transfer failed");
        emit JurorUnstaked(msg.sender, amount);
    }

    // -------------------------
    // Dispute lifecycle
    // -------------------------

    function openDispute(
        DisputeRef calldata ref,
        string calldata evidenceCid
    ) external payable override nonReentrant returns (uint256 disputeId) {
        require(msg.value >= minChallengerStake, "stake too low");
        require(ref.targetContract != address(0), "targetContract=0");
        require(bytes(evidenceCid).length > 0, "evidence required");

        disputeId = nextDisputeId++;

        Dispute storage d = disputes[disputeId];
        d.ref = ref;
        d.challenger = msg.sender;
        d.evidenceCid = evidenceCid;
        d.challengerStake = msg.value;
        d.openedAt = uint64(block.timestamp);
        d.status = DisputeStatus.Open;

        emit DisputeOpened(
            disputeId,
            ref.challengeType,
            msg.sender,
            ref.targetContract,
            ref.targetId,
            ref.targetAccount,
            msg.value,
            evidenceCid
        );

        _selectJury(disputeId);
        _startCommit(disputeId);
    }

    function openDisputeFor(
        DisputeRef calldata ref,
        string calldata evidenceCid,
        address challenger
    ) external payable override nonReentrant returns (uint256 disputeId) {
        if (!allowedClients[msg.sender]) revert NotAllowedClient();
        require(challenger != address(0), "challenger=0");
        require(msg.value >= minChallengerStake, "stake too low");
        require(ref.targetContract != address(0), "targetContract=0");
        require(bytes(evidenceCid).length > 0, "evidence required");

        disputeId = nextDisputeId++;

        Dispute storage d = disputes[disputeId];
        d.ref = ref;
        d.challenger = challenger;
        d.evidenceCid = evidenceCid;
        d.challengerStake = msg.value;
        d.openedAt = uint64(block.timestamp);
        d.status = DisputeStatus.Open;

        emit DisputeOpened(
            disputeId,
            ref.challengeType,
            challenger,
            ref.targetContract,
            ref.targetId,
            ref.targetAccount,
            msg.value,
            evidenceCid
        );

        _selectJury(disputeId);
        _startCommit(disputeId);
    }

    function _selectJury(uint256 disputeId) internal {
        Dispute storage d = disputes[disputeId];
        uint256 poolLen = jurorPool.length;
        require(poolLen >= jurySize, "juror pool too small");

        address[] memory selected = new address[](jurySize);
        uint256 picked = 0;
        uint256 nonce = uint256(keccak256(abi.encodePacked(block.prevrandao, disputeId, block.timestamp)));

        // Simple sampling-with-rejection. Not perfectly unbiased but acceptable for MVP.
        while (picked < jurySize) {
            uint256 idx = nonce % poolLen;
            nonce = uint256(keccak256(abi.encodePacked(nonce, picked)));
            address candidate = jurorPool[idx];
            JurorInfo memory info = jurors[candidate];
            if (!info.active) continue;

            bool duplicate = false;
            for (uint256 i = 0; i < picked; i++) {
                if (selected[i] == candidate) {
                    duplicate = true;
                    break;
                }
            }
            if (duplicate) continue;

            selected[picked] = candidate;
            picked++;
        }

        d.jurors = selected;
        emit JurySelected(disputeId, selected);
    }

    function _startCommit(uint256 disputeId) internal {
        Dispute storage d = disputes[disputeId];
        d.status = DisputeStatus.Committing;
        d.commitDeadline = uint64(block.timestamp) + commitWindow;
        d.revealDeadline = d.commitDeadline + revealWindow;
    }

    function getJurors(uint256 disputeId) external view returns (address[] memory) {
        return disputes[disputeId].jurors;
    }

    function commitVote(uint256 disputeId, bytes32 commitment) external {
        Dispute storage d = disputes[disputeId];
        if (d.status != DisputeStatus.Committing) revert BadStatus();
        if (block.timestamp > d.commitDeadline) revert DeadlinePassed();
        if (!_isJuror(disputeId, msg.sender)) revert NotJuror();

        if (voteCommitments[disputeId][msg.sender] != bytes32(0)) revert AlreadyCommitted();
        voteCommitments[disputeId][msg.sender] = commitment;
        emit VoteCommitted(disputeId, msg.sender, commitment);
    }

    function revealVote(uint256 disputeId, bool uphold, bytes32 salt) external {
        Dispute storage d = disputes[disputeId];
        if (d.status != DisputeStatus.Committing && d.status != DisputeStatus.Revealing) revert BadStatus();
        if (block.timestamp <= d.commitDeadline) revert DeadlineNotReached();
        if (block.timestamp > d.revealDeadline) revert DeadlinePassed();
        if (!_isJuror(disputeId, msg.sender)) revert NotJuror();
        if (voteRevealed[disputeId][msg.sender]) revert AlreadyRevealed();

        // Move to reveal phase on first reveal.
        if (d.status != DisputeStatus.Revealing) {
            d.status = DisputeStatus.Revealing;
        }

        bytes32 committed = voteCommitments[disputeId][msg.sender];
        bytes32 expected = keccak256(abi.encodePacked(uphold, salt));
        if (committed == bytes32(0) || committed != expected) revert InvalidReveal();

        voteRevealed[disputeId][msg.sender] = true;
        if (uphold) d.votesForUpheld += 1;
        else d.votesForRejected += 1;

        emit VoteRevealed(disputeId, msg.sender, uphold);
    }

    function finalize(uint256 disputeId) external nonReentrant {
        Dispute storage d = disputes[disputeId];
        if (d.status != DisputeStatus.Committing && d.status != DisputeStatus.Revealing) revert BadStatus();
        if (block.timestamp <= d.commitDeadline) revert DeadlineNotReached();
        if (block.timestamp <= d.revealDeadline) revert DeadlineNotReached();

        d.status = DisputeStatus.Finalized;

        bool upheld = d.votesForUpheld > d.votesForRejected;

        // By default: loser is challenger if rejected; loser is targetAccount if upheld.
        address winner = upheld ? d.challenger : d.ref.targetAccount;
        address loser = upheld ? d.ref.targetAccount : d.challenger;

        uint256 slashedAmount = d.challengerStake;
        if (upheld) {
            // Loser is target; challenger stake is returned. Slashing is done by client contract.
            slashedAmount = 0;
            _safeTransferETH(d.challenger, d.challengerStake);
        } else {
            // Challenger loses their stake.
            // Reward jurors from challenger stake; remainder sent to targetAccount (if any).
            uint256 jurorRewardTotal = (d.challengerStake * jurorRewardBps) / 10_000;
            uint256 perJuror = jurorRewardTotal / d.jurors.length;
            for (uint256 i = 0; i < d.jurors.length; i++) {
                if (perJuror > 0) _safeTransferETH(d.jurors[i], perJuror);
            }
            uint256 remainder = d.challengerStake - (perJuror * d.jurors.length);
            if (d.ref.targetAccount != address(0) && remainder > 0) {
                _safeTransferETH(d.ref.targetAccount, remainder);
            }
            slashedAmount = d.challengerStake;
        }

        // Notify client contract to update records and/or slash its own stakes.
        // Client contracts are responsible for holding and slashing creator/operator stakes.
        IDisputeClient(d.ref.targetContract).onDisputeVerdict(
            disputeId,
            upheld,
            winner,
            loser,
            slashedAmount
        );

        emit DisputeFinalized(disputeId, upheld, winner, loser, slashedAmount);
    }

    function _isJuror(uint256 disputeId, address a) internal view returns (bool) {
        address[] storage js = disputes[disputeId].jurors;
        for (uint256 i = 0; i < js.length; i++) {
            if (js[i] == a) return true;
        }
        return false;
    }

    function _safeTransferETH(address to, uint256 amount) internal {
        if (amount == 0) return;
        (bool ok, ) = to.call{value: amount}("");
        require(ok, "eth transfer failed");
    }
}

