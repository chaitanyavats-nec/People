// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

/// @notice C08 — Coverage Pattern Contract (taxonomy governance + anchoring hooks).
/// @dev Heavy analytics (NLP/valence/binary framing) are expected off-chain; this contract governs the
///      taxonomy keys used by those systems and provides an anchor point for transparency.
contract CoveragePatternTaxonomy is Ownable2Step {
    struct Category {
        bytes32 id;
        string name;
        string descriptionCid; // IPFS doc describing category + examples
        bool active;
        uint64 updatedAt;
    }

    mapping(bytes32 => Category) public categories;
    bytes32[] private _categoryIds;

    event CategoryUpserted(bytes32 indexed id, string name, string descriptionCid, bool active);

    constructor(address initialOwner) Ownable(initialOwner) {}

    function upsertCategory(bytes32 id, string calldata name, string calldata descriptionCid, bool active) external onlyOwner {
        require(id != bytes32(0), "id=0");
        require(bytes(name).length > 0, "name required");
        require(bytes(descriptionCid).length > 0, "cid required");

        if (categories[id].id == bytes32(0)) {
            _categoryIds.push(id);
        }

        categories[id] = Category({
            id: id,
            name: name,
            descriptionCid: descriptionCid,
            active: active,
            updatedAt: uint64(block.timestamp)
        });

        emit CategoryUpserted(id, name, descriptionCid, active);
    }

    function listCategoryIds() external view returns (bytes32[] memory) {
        return _categoryIds;
    }
}

