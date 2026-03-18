// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

/// @notice C07 — Source Concentration Oracle (Anti-Propaganda / Common Enemy).
/// @dev Off-chain oracle computes citation-chain tracing and anchors results on-chain for auditability.
contract SourceConcentrationOracleAnchor is Ownable2Step {
    struct Anchor {
        bytes32 topicId;
        string primarySourceUri;
        uint16 concentrationBps; // % * 100
        string reportCid; // IPFS report / dataset snapshot
        uint64 timestamp;
    }

    address public oracle;
    mapping(bytes32 => Anchor) public latestByTopic;

    event OracleSet(address indexed oracle);
    event ConcentrationAnchored(bytes32 indexed topicId, string primarySourceUri, uint16 concentrationBps, string reportCid);

    error NotOracle();

    constructor(address initialOwner, address oracleAddress) Ownable(initialOwner) {
        oracle = oracleAddress;
    }

    function setOracle(address oracleAddress) external onlyOwner {
        oracle = oracleAddress;
        emit OracleSet(oracleAddress);
    }

    function anchor(bytes32 topicId, string calldata primarySourceUri, uint16 concentrationBps, string calldata reportCid) external {
        if (msg.sender != oracle) revert NotOracle();
        require(topicId != bytes32(0), "topicId=0");
        require(concentrationBps <= 10_000, "bps");
        require(bytes(primarySourceUri).length > 0, "primary required");
        require(bytes(reportCid).length > 0, "report required");

        latestByTopic[topicId] = Anchor({
            topicId: topicId,
            primarySourceUri: primarySourceUri,
            concentrationBps: concentrationBps,
            reportCid: reportCid,
            timestamp: uint64(block.timestamp)
        });

        emit ConcentrationAnchored(topicId, primarySourceUri, concentrationBps, reportCid);
    }
}

