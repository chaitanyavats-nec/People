// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

interface IProvenanceDispute {
    enum ChallengeType {
        Affiliation,
        Funding,
        Citation,
        Origin,
        ComplaintCampaign,
        NodeCompliance,
        LegalThreat
    }

    struct DisputeRef {
        address targetContract;
        bytes32 targetId; // contract-specific identifier (e.g. contentId, citationId)
        address targetAccount; // creator/operator being challenged (if applicable)
        ChallengeType challengeType;
    }

    function openDispute(
        DisputeRef calldata ref,
        string calldata evidenceCid
    ) external payable returns (uint256 disputeId);

    /// @notice Open a dispute on behalf of an external challenger (for registry-style UX).
    /// @dev Intended for whitelisted client contracts that take the stake and forward it.
    function openDisputeFor(
        DisputeRef calldata ref,
        string calldata evidenceCid,
        address challenger
    ) external payable returns (uint256 disputeId);
}

