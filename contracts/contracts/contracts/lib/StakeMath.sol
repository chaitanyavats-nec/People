// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

library StakeMath {
    /// @dev Linear scaling: base + (reach - threshold) * perUnit, clamped at base when reach<threshold.
    function scaledStake(
        uint256 base,
        uint256 reach,
        uint256 threshold,
        uint256 perUnit
    ) internal pure returns (uint256) {
        if (reach <= threshold) return base;
        unchecked {
            return base + ((reach - threshold) * perUnit);
        }
    }
}

