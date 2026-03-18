// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

import {NodeOperatorRegistry} from "./NodeOperatorRegistry.sol";

/// @notice C11 — Fork Rights & Data Portability (Exit & Fork Rights).
/// @dev On-chain registry for export requests/responses + immutable open-source commitment anchor.
contract ForkRightsDataPortability is Ownable2Step {
    struct ExportRequest {
        address requester;
        string did; // DID string (Ceramic or other)
        address nodeOperator; // current node operator
        string requestCid; // IPFS portable export request object (standard format)
        uint64 timestamp;
        bool fulfilled;
        string responseCid; // IPFS portable export bundle CID
    }

    // AGPL constitutional lock
    bool public licenseCommitted;
    string public agplLicenseCid; // IPFS CID for license + source registry manifest

    NodeOperatorRegistry public nodeRegistry;

    ExportRequest[] private _requests;

    event LicenseCommitted(string agplLicenseCid);
    event NodeRegistrySet(address indexed nodeRegistry);
    event ExportRequested(uint256 indexed requestId, address indexed requester, address indexed nodeOperator, string did, string requestCid);
    event ExportFulfilled(uint256 indexed requestId, address indexed nodeOperator, string responseCid);

    constructor(address initialOwner, address nodeRegistryAddress, string memory initialAgplCid) Ownable(initialOwner) {
        nodeRegistry = NodeOperatorRegistry(nodeRegistryAddress);
        if (bytes(initialAgplCid).length > 0) {
            licenseCommitted = true;
            agplLicenseCid = initialAgplCid;
            emit LicenseCommitted(initialAgplCid);
        }
    }

    function commitAgplLicense(string calldata licenseCid) external onlyOwner {
        require(!licenseCommitted, "already committed");
        require(bytes(licenseCid).length > 0, "cid required");
        licenseCommitted = true;
        agplLicenseCid = licenseCid;
        emit LicenseCommitted(licenseCid);
    }

    function setNodeRegistry(address nodeRegistryAddress) external onlyOwner {
        nodeRegistry = NodeOperatorRegistry(nodeRegistryAddress);
        emit NodeRegistrySet(nodeRegistryAddress);
    }

    function requestExport(string calldata did, address nodeOperator, string calldata requestCid) external returns (uint256 requestId) {
        require(bytes(did).length > 0, "did required");
        require(nodeOperator != address(0), "nodeOperator=0");
        require(bytes(requestCid).length > 0, "cid required");

        requestId = _requests.length;
        _requests.push(
            ExportRequest({
                requester: msg.sender,
                did: did,
                nodeOperator: nodeOperator,
                requestCid: requestCid,
                timestamp: uint64(block.timestamp),
                fulfilled: false,
                responseCid: ""
            })
        );
        emit ExportRequested(requestId, msg.sender, nodeOperator, did, requestCid);
    }

    function fulfillExport(uint256 requestId, string calldata responseCid) external {
        require(requestId < _requests.length, "bad id");
        require(bytes(responseCid).length > 0, "cid required");
        ExportRequest storage r = _requests[requestId];
        require(!r.fulfilled, "fulfilled");
        require(msg.sender == r.nodeOperator, "only node");
        r.fulfilled = true;
        r.responseCid = responseCid;
        emit ExportFulfilled(requestId, msg.sender, responseCid);
    }

    function countRequests() external view returns (uint256) {
        return _requests.length;
    }

    function getRequest(uint256 requestId) external view returns (ExportRequest memory) {
        return _requests[requestId];
    }

    /// @notice Convenience wrapper: if a node refuses export, a user can challenge it via NodeOperatorRegistry.
    function challengeExportRefusal(address nodeOperator, string calldata evidenceCid) external payable returns (uint256 disputeId) {
        disputeId = nodeRegistry.challengeNode{value: msg.value}(nodeOperator, evidenceCid);
    }
}

