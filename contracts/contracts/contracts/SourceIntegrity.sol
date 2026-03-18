// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {IDisputeClient} from "./interfaces/IDisputeClient.sol";
import {IProvenanceDispute} from "./interfaces/IProvenanceDispute.sol";

/// @notice C03 — Source Integrity (Sourcing & Provenance).
contract SourceIntegrity is Ownable2Step, ReentrancyGuard, IDisputeClient {
    enum RelationshipType {
        Supports,
        Contradicts,
        Contextualises,
        Quotes
    }

    enum SourceClass {
        Unverified,
        Primary,
        Secondary,
        Tertiary,
        Institutional
    }

    struct Citation {
        bytes32 citationId;
        address creator;
        bytes32 contentId;
        string sourceUri; // URL or identifier
        string claim; // specific claim derived from source
        RelationshipType relationship;
        string snapshotCid; // IPFS snapshot of cited content at citation time
        SourceClass sourceClass; // classification at time of citation
        uint64 timestamp;
        bool disputed;
    }

    struct DisputeLink {
        bytes32 citationId;
        address creator;
        bytes32 contentId;
        address challenger;
    }

    IProvenanceDispute public disputeHub;

    // citationId => citation
    mapping(bytes32 => Citation) public citations;
    // creator => contentId => list of citationIds
    mapping(address => mapping(bytes32 => bytes32[])) private _citationsByContent;

    // Community-maintained (here: owner-managed) classification oracle
    mapping(bytes32 => SourceClass) public sourceClassification; // key = keccak256(bytes(sourceUri))

    // Reputation (simple on-chain score; you can replace with richer metrics off-chain)
    mapping(address => int256) public citationReputation;

    mapping(uint256 => DisputeLink) public disputeLinks;

    event SourceClassified(string sourceUri, SourceClass sourceClass);
    event CitationRecorded(
        bytes32 indexed citationId,
        address indexed creator,
        bytes32 indexed contentId,
        string sourceUri,
        RelationshipType relationship,
        SourceClass sourceClass,
        string snapshotCid
    );
    event CitationChallenged(uint256 indexed disputeId, bytes32 indexed citationId, address indexed challenger, string evidenceCid);
    event CitationFlaggedDisputed(uint256 indexed disputeId, bytes32 indexed citationId);
    event CitationCleared(uint256 indexed disputeId, bytes32 indexed citationId);

    error OnlyDisputeHub();

    constructor(address initialOwner, address disputeHubAddress) Ownable(initialOwner) {
        disputeHub = IProvenanceDispute(disputeHubAddress);
    }

    function setDisputeHub(address disputeHubAddress) external onlyOwner {
        disputeHub = IProvenanceDispute(disputeHubAddress);
    }

    function classifySource(string calldata sourceUri, SourceClass cls) external onlyOwner {
        bytes32 key = keccak256(bytes(sourceUri));
        sourceClassification[key] = cls;
        emit SourceClassified(sourceUri, cls);
    }

    function recordCitation(
        bytes32 contentId,
        string calldata sourceUri,
        string calldata claim,
        RelationshipType relationship,
        string calldata snapshotCid
    ) external nonReentrant returns (bytes32 citationId) {
        require(contentId != bytes32(0), "contentId=0");
        require(bytes(sourceUri).length > 0, "sourceUri required");
        require(bytes(snapshotCid).length > 0, "snapshotCid required");

        SourceClass cls = sourceClassification[keccak256(bytes(sourceUri))];
        if (cls == SourceClass.Unverified) {
            // default is Unverified; kept explicit for readers.
        }

        uint256 idx = _citationsByContent[msg.sender][contentId].length;
        citationId = keccak256(abi.encodePacked(msg.sender, contentId, idx, block.chainid));

        citations[citationId] = Citation({
            citationId: citationId,
            creator: msg.sender,
            contentId: contentId,
            sourceUri: sourceUri,
            claim: claim,
            relationship: relationship,
            snapshotCid: snapshotCid,
            sourceClass: cls,
            timestamp: uint64(block.timestamp),
            disputed: false
        });

        _citationsByContent[msg.sender][contentId].push(citationId);

        // Simple positive reputation for providing structured citation.
        citationReputation[msg.sender] += 1;

        emit CitationRecorded(citationId, msg.sender, contentId, sourceUri, relationship, cls, snapshotCid);
    }

    function listCitations(address creator, bytes32 contentId) external view returns (bytes32[] memory) {
        return _citationsByContent[creator][contentId];
    }

    function challengeCitation(bytes32 citationId, string calldata evidenceCid) external payable nonReentrant returns (uint256 disputeId) {
        require(bytes(evidenceCid).length > 0, "evidence required");
        Citation storage c = citations[citationId];
        require(c.timestamp != 0, "no citation");

        IProvenanceDispute.DisputeRef memory ref = IProvenanceDispute.DisputeRef({
            targetContract: address(this),
            targetId: citationId,
            targetAccount: c.creator,
            challengeType: IProvenanceDispute.ChallengeType.Citation
        });

        disputeId = disputeHub.openDisputeFor{value: msg.value}(ref, evidenceCid, msg.sender);
        disputeLinks[disputeId] = DisputeLink({citationId: citationId, creator: c.creator, contentId: c.contentId, challenger: msg.sender});

        emit CitationChallenged(disputeId, citationId, msg.sender, evidenceCid);
    }

    function onDisputeVerdict(
        uint256 disputeId,
        bool upheld,
        address, /* winner */
        address, /* loser */
        uint256 /* slashedAmountFromHub */
    ) external nonReentrant {
        if (msg.sender != address(disputeHub)) revert OnlyDisputeHub();

        DisputeLink memory link = disputeLinks[disputeId];
        Citation storage c = citations[link.citationId];

        if (upheld) {
            c.disputed = true;
            citationReputation[c.creator] -= 3;
            emit CitationFlaggedDisputed(disputeId, link.citationId);
        } else {
            emit CitationCleared(disputeId, link.citationId);
        }
    }
}

