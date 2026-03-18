// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {IDisputeClient} from "./interfaces/IDisputeClient.sol";
import {IProvenanceDispute} from "./interfaces/IProvenanceDispute.sol";

/// @notice C04 — Coordinated Complaint Registry (Anti-Propaganda / Flak).
/// @dev Records reports on-chain. Coordination detection is expected to be computed off-chain and
///      anchored here (confidence + analysis CID). When confidence is high, a dispute is opened.
contract CoordinatedComplaintRegistry is Ownable2Step, ReentrancyGuard, IDisputeClient {
    struct Report {
        address reporter;
        bytes32 contentId;
        string reason;
        uint64 timestamp;
    }

    struct CoordinationFlag {
        bool flagged;
        uint16 confidenceBps; // 0..10000
        string analysisCid; // IPFS CID for pattern evidence
        uint64 flaggedAt;
        uint256 disputeId; // optional
    }

    struct DisputeLink {
        bytes32 contentId;
        address reporterOrOracle;
    }

    IProvenanceDispute public disputeHub;

    // contentId => reports
    mapping(bytes32 => Report[]) private _reports;
    // contentId => coordination
    mapping(bytes32 => CoordinationFlag) public coordination;

    // reporter => simple credibility score (starts at 0; decreases on bad-faith upheld disputes)
    mapping(address => int256) public reporterCredibility;

    mapping(uint256 => DisputeLink) public disputeLinks;

    uint16 public coordinationThresholdBps = 8000; // 80%
    address public patternOracle; // backend node allowed to anchor flags (optional)

    event ReportRecorded(address indexed reporter, bytes32 indexed contentId, string reason);
    event CoordinationFlagged(bytes32 indexed contentId, uint16 confidenceBps, string analysisCid, uint256 disputeId);
    event PatternOracleSet(address indexed oracle);

    error OnlyDisputeHub();
    error NotOracle();

    constructor(address initialOwner, address disputeHubAddress, address oracle) Ownable(initialOwner) {
        disputeHub = IProvenanceDispute(disputeHubAddress);
        patternOracle = oracle;
    }

    function setDisputeHub(address disputeHubAddress) external onlyOwner {
        disputeHub = IProvenanceDispute(disputeHubAddress);
    }

    function setPatternOracle(address oracle) external onlyOwner {
        patternOracle = oracle;
        emit PatternOracleSet(oracle);
    }

    function setCoordinationThreshold(uint16 thresholdBps) external onlyOwner {
        require(thresholdBps <= 10_000, "bps");
        coordinationThresholdBps = thresholdBps;
    }

    function reportContent(bytes32 contentId, string calldata reason) external nonReentrant {
        require(contentId != bytes32(0), "contentId=0");
        require(bytes(reason).length > 0, "reason required");
        _reports[contentId].push(Report({reporter: msg.sender, contentId: contentId, reason: reason, timestamp: uint64(block.timestamp)}));
        emit ReportRecorded(msg.sender, contentId, reason);
    }

    function getReports(bytes32 contentId) external view returns (Report[] memory) {
        return _reports[contentId];
    }

    /// @notice Anchor coordination analysis and optionally open a dispute (auto-jury referral).
    /// @dev If `patternOracle` is set, only it may call this function.
    function flagCoordinatedCampaign(
        bytes32 contentId,
        uint16 confidenceBps,
        string calldata analysisCid
    ) external payable nonReentrant returns (uint256 disputeId) {
        require(contentId != bytes32(0), "contentId=0");
        require(confidenceBps <= 10_000, "bps");
        require(bytes(analysisCid).length > 0, "analysis required");
        if (patternOracle != address(0) && msg.sender != patternOracle) revert NotOracle();

        CoordinationFlag storage f = coordination[contentId];
        f.flagged = true;
        f.confidenceBps = confidenceBps;
        f.analysisCid = analysisCid;
        f.flaggedAt = uint64(block.timestamp);

        if (confidenceBps >= coordinationThresholdBps) {
            IProvenanceDispute.DisputeRef memory ref = IProvenanceDispute.DisputeRef({
                targetContract: address(this),
                targetId: contentId,
                targetAccount: address(0),
                challengeType: IProvenanceDispute.ChallengeType.ComplaintCampaign
            });
            disputeId = disputeHub.openDisputeFor{value: msg.value}(ref, analysisCid, msg.sender);
            f.disputeId = disputeId;
            disputeLinks[disputeId] = DisputeLink({contentId: contentId, reporterOrOracle: msg.sender});
        } else {
            require(msg.value == 0, "no stake unless dispute");
        }

        emit CoordinationFlagged(contentId, confidenceBps, analysisCid, disputeId);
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
        // If the dispute upholds that there was coordination/bad faith, penalize reporters in the window off-chain.
        // On-chain we only penalize the oracle caller if it submitted a frivolous flag and lost.
        if (!upheld) {
            reporterCredibility[link.reporterOrOracle] -= 1;
        }
    }
}

