// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {IDisputeClient} from "./interfaces/IDisputeClient.sol";
import {IProvenanceDispute} from "./interfaces/IProvenanceDispute.sol";
import {StakeMath} from "./lib/StakeMath.sol";

/// @notice C02 — Funding Disclosure (Sourcing & Provenance).
contract FundingDisclosure is Ownable2Step, ReentrancyGuard, IDisputeClient {
    using StakeMath for uint256;

    enum DisclosureState {
        SelfFundedIndependent,
        GrantFunded,
        Commissioned,
        InstitutionallyProduced,
        UndisclosedPendingChallenge
    }

    struct Disclosure {
        address creator;
        bytes32 contentId; // off-chain content identifier (hash)
        DisclosureState state;
        string funderOrCommissioner; // human-readable or DID / org id
        string cid; // IPFS doc for full disclosure statement + signature payload
        uint256 stakedAmount;
        uint64 timestamp;
        bool challenged;
        bool slashed;
    }

    struct DisputeLink {
        address creator;
        bytes32 contentId;
        address challenger;
    }

    IProvenanceDispute public disputeHub;

    // creator => contentId => disclosure record
    mapping(address => mapping(bytes32 => Disclosure)) public disclosures;
    // creator => list of contentIds for indexing convenience
    mapping(address => bytes32[]) private _creatorContentIndex;
    // disputeId => link
    mapping(uint256 => DisputeLink) public disputeLinks;

    // Reach threshold enforcement
    uint256 public reachThreshold = 10_000;
    uint256 public baseStake = 0.005 ether;
    uint256 public stakePerReachUnit = 0.000000005 ether;

    event FundingDisclosed(
        address indexed creator,
        bytes32 indexed contentId,
        DisclosureState state,
        string funderOrCommissioner,
        string cid,
        uint256 stake
    );
    event DisclosureChallenged(uint256 indexed disputeId, address indexed creator, bytes32 indexed contentId, address challenger, string evidenceCid);
    event DisclosureSlashed(uint256 indexed disputeId, address indexed creator, bytes32 indexed contentId, uint256 amount);
    event DisclosureUpheld(uint256 indexed disputeId, address indexed creator, bytes32 indexed contentId);

    error OnlyDisputeHub();

    constructor(address initialOwner, address disputeHubAddress) Ownable(initialOwner) {
        disputeHub = IProvenanceDispute(disputeHubAddress);
    }

    function setConfig(uint256 _reachThreshold, uint256 _baseStake, uint256 _stakePerReachUnit) external onlyOwner {
        reachThreshold = _reachThreshold;
        baseStake = _baseStake;
        stakePerReachUnit = _stakePerReachUnit;
    }

    function setDisputeHub(address disputeHubAddress) external onlyOwner {
        disputeHub = IProvenanceDispute(disputeHubAddress);
    }

    /// @notice Record a funding disclosure for a content item. Stake is required only above the reach threshold.
    function disclose(
        bytes32 contentId,
        DisclosureState state,
        string calldata funderOrCommissioner,
        string calldata cid,
        uint256 reach
    ) external payable nonReentrant {
        require(contentId != bytes32(0), "contentId=0");
        require(bytes(cid).length > 0, "cid required");

        uint256 requiredStake = 0;
        if (reach >= reachThreshold) {
            requiredStake = StakeMath.scaledStake(baseStake, reach, reachThreshold, stakePerReachUnit);
            require(msg.value >= requiredStake, "stake required");
        } else {
            require(msg.value == 0, "no stake below threshold");
        }

        Disclosure storage d = disclosures[msg.sender][contentId];
        bool isNew = (d.timestamp == 0);
        if (isNew) _creatorContentIndex[msg.sender].push(contentId);

        disclosures[msg.sender][contentId] = Disclosure({
            creator: msg.sender,
            contentId: contentId,
            state: state,
            funderOrCommissioner: funderOrCommissioner,
            cid: cid,
            stakedAmount: msg.value,
            timestamp: uint64(block.timestamp),
            challenged: false,
            slashed: false
        });

        emit FundingDisclosed(msg.sender, contentId, state, funderOrCommissioner, cid, msg.value);
    }

    /// @notice Default disclosure state if none exists is "SelfFundedIndependent" (challengeable off-chain).
    function getEffectiveDisclosure(address creator, bytes32 contentId) external view returns (DisclosureState state, string memory cid) {
        Disclosure storage d = disclosures[creator][contentId];
        if (d.timestamp == 0) {
            return (DisclosureState.SelfFundedIndependent, "");
        }
        return (d.state, d.cid);
    }

    function listCreatorContentIds(address creator) external view returns (bytes32[] memory) {
        return _creatorContentIndex[creator];
    }

    function challengeDisclosure(
        address creator,
        bytes32 contentId,
        string calldata evidenceCid
    ) external payable nonReentrant returns (uint256 disputeId) {
        require(bytes(evidenceCid).length > 0, "evidence required");
        Disclosure storage d = disclosures[creator][contentId];
        require(d.timestamp != 0, "no disclosure");
        require(!d.slashed, "already slashed");
        d.challenged = true;

        IProvenanceDispute.DisputeRef memory ref = IProvenanceDispute.DisputeRef({
            targetContract: address(this),
            targetId: keccak256(abi.encodePacked("FUNDING_DISC", creator, contentId)),
            targetAccount: creator,
            challengeType: IProvenanceDispute.ChallengeType.Funding
        });

        disputeId = disputeHub.openDisputeFor{value: msg.value}(ref, evidenceCid, msg.sender);
        disputeLinks[disputeId] = DisputeLink({creator: creator, contentId: contentId, challenger: msg.sender});
        emit DisclosureChallenged(disputeId, creator, contentId, msg.sender, evidenceCid);
    }

    function onDisputeVerdict(
        uint256 disputeId,
        bool upheld,
        address winner,
        address, /* loser */
        uint256 /* slashedAmountFromHub */
    ) external nonReentrant {
        if (msg.sender != address(disputeHub)) revert OnlyDisputeHub();
        DisputeLink memory link = disputeLinks[disputeId];
        Disclosure storage d = disclosures[link.creator][link.contentId];

        if (!upheld) {
            emit DisclosureUpheld(disputeId, link.creator, link.contentId);
            return;
        }

        uint256 amount = d.stakedAmount;
        d.stakedAmount = 0;
        d.slashed = true;
        d.state = DisclosureState.UndisclosedPendingChallenge;

        if (amount > 0) {
            (bool ok, ) = winner.call{value: amount}("");
            require(ok, "transfer failed");
        }

        emit DisclosureSlashed(disputeId, link.creator, link.contentId, amount);
    }
}

