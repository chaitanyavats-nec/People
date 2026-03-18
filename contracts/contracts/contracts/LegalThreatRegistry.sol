// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

/// @notice C06 — Legal Threat Registry (Anti-Propaganda / Flak).
/// @dev Stores an append-only anchor to an IPFS ledger entry (CID). The append-only ledger itself
///      lives on IPFS; this contract provides a tamper-evident timestamped index.
contract LegalThreatRegistry is Ownable2Step {
    struct ThreatAnchor {
        address creator;
        bytes32 contentId; // optional: targeted content (hash)
        bytes32 ledgerEntryHash; // keccak256(bytes(cid)) for compactness
        string cid; // full ledger entry CID (optional but convenient)
        uint64 threatDate; // user-provided date (unix seconds)
        uint64 timestamp; // on-chain time
    }

    ThreatAnchor[] private _anchors;

    event LegalThreatAnchored(
        uint256 indexed index,
        address indexed creator,
        bytes32 indexed contentId,
        bytes32 ledgerEntryHash,
        string cid,
        uint64 threatDate
    );

    constructor(address initialOwner) Ownable(initialOwner) {}

    function anchorThreat(bytes32 contentId, string calldata cid, uint64 threatDate) external returns (uint256 index) {
        require(bytes(cid).length > 0, "cid required");
        bytes32 h = keccak256(bytes(cid));
        index = _anchors.length;
        _anchors.push(
            ThreatAnchor({
                creator: msg.sender,
                contentId: contentId,
                ledgerEntryHash: h,
                cid: cid,
                threatDate: threatDate,
                timestamp: uint64(block.timestamp)
            })
        );
        emit LegalThreatAnchored(index, msg.sender, contentId, h, cid, threatDate);
    }

    function count() external view returns (uint256) {
        return _anchors.length;
    }

    function get(uint256 index) external view returns (ThreatAnchor memory) {
        return _anchors[index];
    }
}

