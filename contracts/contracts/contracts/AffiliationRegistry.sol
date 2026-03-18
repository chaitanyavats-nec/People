// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {IDisputeClient} from "./interfaces/IDisputeClient.sol";
import {IProvenanceDispute} from "./interfaces/IProvenanceDispute.sol";
import {StakeMath} from "./lib/StakeMath.sol";

/// @notice C01 — Affiliation Registry (Sourcing & Provenance).
/// @dev Stores IPFS CIDs on-chain and holds creator stakes for slashing via ProvenanceDispute verdicts.
contract AffiliationRegistry is Ownable2Step, ReentrancyGuard, IDisputeClient {
    using StakeMath for uint256;

    struct Declaration {
        address creator;
        string cid; // full affiliation doc stored on IPFS
        uint256 stakedAmount;
        uint64 timestamp;
        bool challenged;
        bool slashed;
    }

    struct DisputeLink {
        address creator;
        uint256 declarationIndex;
        address challenger;
    }

    IProvenanceDispute public disputeHub;

    // creator => history of declarations (append-only)
    mapping(address => Declaration[]) private _declarations;
    // disputeId => link
    mapping(uint256 => DisputeLink) public disputeLinks;

    // Stake config
    uint256 public baseStake = 0.01 ether;
    uint256 public reachThreshold = 10_000; // followers/reach units (off-chain measured)
    uint256 public stakePerReachUnit = 0.00000001 ether; // per follower above threshold

    event AffiliationDeclared(address indexed creator, uint256 indexed index, string cid, uint256 stake);
    event DeclarationChallenged(
        uint256 indexed disputeId,
        address indexed creator,
        uint256 indexed declarationIndex,
        address challenger,
        string evidenceCid
    );
    event DeclarationSlashed(uint256 indexed disputeId, address indexed creator, uint256 indexed declarationIndex, uint256 amount);
    event DeclarationUpheld(uint256 indexed disputeId, address indexed creator, uint256 indexed declarationIndex);

    error OnlyDisputeHub();

    constructor(address initialOwner, address disputeHubAddress) Ownable(initialOwner) {
        disputeHub = IProvenanceDispute(disputeHubAddress);
    }

    function setStakeConfig(uint256 _baseStake, uint256 _reachThreshold, uint256 _stakePerReachUnit) external onlyOwner {
        baseStake = _baseStake;
        reachThreshold = _reachThreshold;
        stakePerReachUnit = _stakePerReachUnit;
    }

    function setDisputeHub(address disputeHubAddress) external onlyOwner {
        disputeHub = IProvenanceDispute(disputeHubAddress);
    }

    /// @notice Publish a new affiliation declaration CID and stake it.
    /// @param cid IPFS CID of the structured affiliation document
    /// @param reach Current reach/follower count used to scale required stake
    function declareAffiliations(string calldata cid, uint256 reach) external payable nonReentrant returns (uint256 index) {
        require(bytes(cid).length > 0, "cid required");
        uint256 requiredStake = StakeMath.scaledStake(baseStake, reach, reachThreshold, stakePerReachUnit);
        require(msg.value >= requiredStake, "insufficient stake");

        index = _declarations[msg.sender].length;
        _declarations[msg.sender].push(
            Declaration({
                creator: msg.sender,
                cid: cid,
                stakedAmount: msg.value,
                timestamp: uint64(block.timestamp),
                challenged: false,
                slashed: false
            })
        );

        emit AffiliationDeclared(msg.sender, index, cid, msg.value);
    }

    function getDeclarations(address creator) external view returns (Declaration[] memory) {
        return _declarations[creator];
    }

    function getDeclarationCount(address creator) external view returns (uint256) {
        return _declarations[creator].length;
    }

    /// @notice Challenge a declaration with evidence; opens a dispute in the hub.
    function challengeDeclaration(
        address creator,
        uint256 declarationIndex,
        string calldata evidenceCid
    ) external payable nonReentrant returns (uint256 disputeId) {
        require(bytes(evidenceCid).length > 0, "evidence required");
        require(declarationIndex < _declarations[creator].length, "bad index");

        Declaration storage decl = _declarations[creator][declarationIndex];
        require(!decl.slashed, "already slashed");
        decl.challenged = true;

        IProvenanceDispute.DisputeRef memory ref = IProvenanceDispute.DisputeRef({
            targetContract: address(this),
            targetId: keccak256(abi.encodePacked("AFFILIATION_DECL", creator, declarationIndex)),
            targetAccount: creator,
            challengeType: IProvenanceDispute.ChallengeType.Affiliation
        });

        disputeId = disputeHub.openDisputeFor{value: msg.value}(ref, evidenceCid, msg.sender);
        disputeLinks[disputeId] = DisputeLink({creator: creator, declarationIndex: declarationIndex, challenger: msg.sender});

        emit DeclarationChallenged(disputeId, creator, declarationIndex, msg.sender, evidenceCid);
    }

    /// @inheritdoc IDisputeClient
    function onDisputeVerdict(
        uint256 disputeId,
        bool upheld,
        address winner,
        address, /* loser */
        uint256 /* slashedAmountFromHub */
    ) external nonReentrant {
        if (msg.sender != address(disputeHub)) revert OnlyDisputeHub();

        DisputeLink memory link = disputeLinks[disputeId];
        Declaration storage decl = _declarations[link.creator][link.declarationIndex];

        if (!upheld) {
            emit DeclarationUpheld(disputeId, link.creator, link.declarationIndex);
            return;
        }

        // Challenge upheld: slash creator stake held in this contract for this declaration.
        uint256 amount = decl.stakedAmount;
        decl.stakedAmount = 0;
        decl.slashed = true;

        if (amount > 0) {
            (bool ok, ) = winner.call{value: amount}("");
            require(ok, "transfer failed");
        }

        emit DeclarationSlashed(disputeId, link.creator, link.declarationIndex, amount);
    }
}