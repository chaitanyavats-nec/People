// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

import {IDisputeClient} from "./interfaces/IDisputeClient.sol";
import {IProvenanceDispute} from "./interfaces/IProvenanceDispute.sol";

/// @notice C09 — Node Operator Registry (Infrastructure Ownership).
contract NodeOperatorRegistry is Ownable2Step, ReentrancyGuard, IDisputeClient {
    enum NodeStatus {
        None,
        Active,
        Slashed,
        Ejected
    }

    struct NodeInfo {
        address operator;
        string endpoint; // e.g. ActivityPub base URL
        string constitutionCid; // machine-readable constitution document
        uint256 stakedAmount;
        uint64 registeredAt;
        uint64 updatedAt;
        NodeStatus status;
    }

    struct DisputeLink {
        address operator;
        address challenger;
        string evidenceCid;
    }

    IProvenanceDispute public disputeHub;
    mapping(address => NodeInfo) public nodes;
    address[] private _operators;

    mapping(uint256 => DisputeLink) public disputeLinks;

    uint256 public minOperatorStake = 0.05 ether;

    event NodeRegistered(address indexed operator, string endpoint, string constitutionCid, uint256 stake);
    event NodeUpdated(address indexed operator, string endpoint, string constitutionCid);
    event NodeChallenged(uint256 indexed disputeId, address indexed operator, address indexed challenger, string evidenceCid);
    event NodeSlashed(uint256 indexed disputeId, address indexed operator, uint256 amount);
    event NodeEjected(address indexed operator);

    error OnlyDisputeHub();

    constructor(address initialOwner, address disputeHubAddress) Ownable(initialOwner) {
        disputeHub = IProvenanceDispute(disputeHubAddress);
    }

    function setDisputeHub(address disputeHubAddress) external onlyOwner {
        disputeHub = IProvenanceDispute(disputeHubAddress);
    }

    function setMinOperatorStake(uint256 stake) external onlyOwner {
        minOperatorStake = stake;
    }

    function registerNode(string calldata endpoint, string calldata constitutionCid) external payable nonReentrant {
        require(bytes(endpoint).length > 0, "endpoint required");
        require(bytes(constitutionCid).length > 0, "constitution required");
        require(msg.value >= minOperatorStake, "stake too low");

        NodeInfo storage n = nodes[msg.sender];
        bool isNew = (n.status == NodeStatus.None);
        require(isNew || n.status == NodeStatus.Active, "not registrable");

        if (isNew) _operators.push(msg.sender);

        nodes[msg.sender] = NodeInfo({
            operator: msg.sender,
            endpoint: endpoint,
            constitutionCid: constitutionCid,
            stakedAmount: n.stakedAmount + msg.value,
            registeredAt: isNew ? uint64(block.timestamp) : n.registeredAt,
            updatedAt: uint64(block.timestamp),
            status: NodeStatus.Active
        });

        emit NodeRegistered(msg.sender, endpoint, constitutionCid, msg.value);
    }

    function updateNode(string calldata endpoint, string calldata constitutionCid) external nonReentrant {
        NodeInfo storage n = nodes[msg.sender];
        require(n.status == NodeStatus.Active, "not active");
        require(bytes(endpoint).length > 0, "endpoint required");
        require(bytes(constitutionCid).length > 0, "constitution required");
        n.endpoint = endpoint;
        n.constitutionCid = constitutionCid;
        n.updatedAt = uint64(block.timestamp);
        emit NodeUpdated(msg.sender, endpoint, constitutionCid);
    }

    function listOperators() external view returns (address[] memory) {
        return _operators;
    }

    function challengeNode(address operator, string calldata evidenceCid) external payable nonReentrant returns (uint256 disputeId) {
        require(bytes(evidenceCid).length > 0, "evidence required");
        NodeInfo storage n = nodes[operator];
        require(n.status == NodeStatus.Active, "not active");

        IProvenanceDispute.DisputeRef memory ref = IProvenanceDispute.DisputeRef({
            targetContract: address(this),
            targetId: keccak256(abi.encodePacked("NODE", operator)),
            targetAccount: operator,
            challengeType: IProvenanceDispute.ChallengeType.NodeCompliance
        });

        disputeId = disputeHub.openDisputeFor{value: msg.value}(ref, evidenceCid, msg.sender);
        disputeLinks[disputeId] = DisputeLink({operator: operator, challenger: msg.sender, evidenceCid: evidenceCid});

        emit NodeChallenged(disputeId, operator, msg.sender, evidenceCid);
    }

    /// @notice Governance ejection (constitutional decision outside dispute flow).
    function ejectNode(address operator) external onlyOwner {
        NodeInfo storage n = nodes[operator];
        require(n.status == NodeStatus.Active || n.status == NodeStatus.Slashed, "bad status");
        n.status = NodeStatus.Ejected;
        emit NodeEjected(operator);
    }

    function withdrawStake(uint256 amount) external nonReentrant {
        NodeInfo storage n = nodes[msg.sender];
        require(n.status != NodeStatus.Active, "only inactive");
        require(amount > 0 && amount <= n.stakedAmount, "bad amount");
        n.stakedAmount -= amount;
        (bool ok, ) = msg.sender.call{value: amount}("");
        require(ok, "transfer failed");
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
        NodeInfo storage n = nodes[link.operator];
        if (!upheld) return;

        // Slash stake held here and mark as slashed (node can later recover status through governance).
        uint256 amount = n.stakedAmount;
        n.stakedAmount = 0;
        n.status = NodeStatus.Slashed;

        if (amount > 0) {
            (bool ok, ) = winner.call{value: amount}("");
            require(ok, "transfer failed");
        }
        emit NodeSlashed(disputeId, link.operator, amount);
    }
}

