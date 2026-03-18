// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

interface IDisputeClient {
    /// @notice Called by the dispute hub when a dispute is finalized.
    /// @param disputeId The dispute id in the hub.
    /// @param upheld True if the challenge is upheld.
    /// @param winner The address that won (challenger if upheld, otherwise target/creator).
    /// @param loser The address that lost.
    /// @param slashedAmount Amount taken from the loser stake (may be zero).
    function onDisputeVerdict(
        uint256 disputeId,
        bool upheld,
        address winner,
        address loser,
        uint256 slashedAmount
    ) external;
}

