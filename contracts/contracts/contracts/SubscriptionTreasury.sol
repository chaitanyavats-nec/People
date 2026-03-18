// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @notice C10 — Subscription & Treasury Flow (Economic Ownership).
/// @dev MVP ETH treasury with configurable splits. You can later swap intake to ERC20 or stream
///      distributions via Superfluid while preserving the accounting/events.
contract SubscriptionTreasury is Ownable2Step, ReentrancyGuard {
    enum Pool {
        ProtocolMaintenance,
        CreatorRewards,
        NodeOperatorRewards,
        CommunityGrants,
        SubsidyFund
    }

    struct SplitBps {
        uint16 protocolMaintenance;
        uint16 creatorRewards;
        uint16 nodeOperatorRewards;
        uint16 communityGrants;
        uint16 subsidyFund;
    }

    SplitBps public split;

    mapping(Pool => uint256) public poolBalances;
    mapping(address => uint256) public userPaidTotal;

    event SubscriptionPaid(address indexed payer, uint256 amount, uint256 timestamp);
    event SplitUpdated(SplitBps split);
    event PoolWithdrawn(Pool indexed pool, address indexed to, uint256 amount);
    event CreatorRewardsDistributed(uint256 total, uint256 recipients);

    constructor(address initialOwner, SplitBps memory initialSplit) Ownable(initialOwner) {
        _setSplit(initialSplit);
    }

    receive() external payable {
        _handlePayment(msg.sender, msg.value);
    }

    function paySubscription() external payable nonReentrant {
        _handlePayment(msg.sender, msg.value);
    }

    function setSplit(SplitBps calldata newSplit) external onlyOwner {
        _setSplit(newSplit);
    }

    function _setSplit(SplitBps memory s) internal {
        uint256 total =
            uint256(s.protocolMaintenance) +
            s.creatorRewards +
            s.nodeOperatorRewards +
            s.communityGrants +
            s.subsidyFund;
        require(total == 10_000, "split must be 100%");
        split = s;
        emit SplitUpdated(s);
    }

    function _handlePayment(address payer, uint256 amount) internal {
        require(amount > 0, "amount=0");
        userPaidTotal[payer] += amount;

        poolBalances[Pool.ProtocolMaintenance] += (amount * split.protocolMaintenance) / 10_000;
        poolBalances[Pool.CreatorRewards] += (amount * split.creatorRewards) / 10_000;
        poolBalances[Pool.NodeOperatorRewards] += (amount * split.nodeOperatorRewards) / 10_000;
        poolBalances[Pool.CommunityGrants] += (amount * split.communityGrants) / 10_000;

        // remainder goes to subsidy (handles rounding)
        uint256 allocated =
            (amount * split.protocolMaintenance) / 10_000 +
            (amount * split.creatorRewards) / 10_000 +
            (amount * split.nodeOperatorRewards) / 10_000 +
            (amount * split.communityGrants) / 10_000;
        poolBalances[Pool.SubsidyFund] += (amount - allocated);

        emit SubscriptionPaid(payer, amount, block.timestamp);
    }

    function withdrawPool(Pool pool, address payable to, uint256 amount) external onlyOwner nonReentrant {
        require(to != address(0), "to=0");
        require(amount > 0 && amount <= poolBalances[pool], "bad amount");
        poolBalances[pool] -= amount;
        (bool ok, ) = to.call{value: amount}("");
        require(ok, "transfer failed");
        emit PoolWithdrawn(pool, to, amount);
    }

    function distributeCreatorRewards(address payable[] calldata recipients, uint256[] calldata amounts) external onlyOwner nonReentrant {
        require(recipients.length == amounts.length, "len mismatch");
        uint256 total = 0;
        for (uint256 i = 0; i < amounts.length; i++) total += amounts[i];
        require(total <= poolBalances[Pool.CreatorRewards], "insufficient pool");

        poolBalances[Pool.CreatorRewards] -= total;
        for (uint256 i = 0; i < recipients.length; i++) {
            (bool ok, ) = recipients[i].call{value: amounts[i]}("");
            require(ok, "transfer failed");
        }
        emit CreatorRewardsDistributed(total, recipients.length);
    }
}

