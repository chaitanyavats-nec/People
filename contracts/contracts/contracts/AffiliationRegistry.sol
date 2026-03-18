// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

contract AffiliationRegistry {

    // Each affiliation declaration
    struct Declaration {
        address creator;
        string ipfsHash;        // points to full affiliation document on IPFS
        uint256 stakedAmount;   // stake put up by creator
        uint256 timestamp;
        bool challenged;
        bool slashed;
    }

    // Storage
    mapping(address => Declaration[]) public declarations;
    mapping(address => uint256) public reputationScore;
    
    uint256 public constant MINIMUM_STAKE = 0.01 ether;

    // Events — emitted when things happen, readable by the frontend
    event AffiliationDeclared(
        address indexed creator,
        string ipfsHash,
        uint256 stakedAmount,
        uint256 timestamp
    );
    
    event DeclarationChallenged(
        address indexed creator,
        uint256 declarationIndex,
        address indexed challenger
    );
    
    event StakeSlashed(
        address indexed creator,
        uint256 declarationIndex,
        uint256 amount
    );

    // Creator declares their affiliations
    function declare(string calldata ipfsHash) external payable {
        require(msg.value >= MINIMUM_STAKE, "Stake too low");
        require(bytes(ipfsHash).length > 0, "IPFS hash required");

        declarations[msg.sender].push(Declaration({
            creator: msg.sender,
            ipfsHash: ipfsHash,
            stakedAmount: msg.value,
            timestamp: block.timestamp,
            challenged: false,
            slashed: false
        }));

        reputationScore[msg.sender] += 10;

        emit AffiliationDeclared(
            msg.sender,
            ipfsHash,
            msg.value,
            block.timestamp
        );
    }

    // Get all declarations for a creator
    function getDeclarations(address creator) 
        external 
        view 
        returns (Declaration[] memory) 
    {
        return declarations[creator];
    }

    // Get declaration count for a creator
    function getDeclarationCount(address creator) 
        external 
        view 
        returns (uint256) 
    {
        return declarations[creator].length;
    }

    // Get reputation score
    function getReputation(address creator)
        external
        view
        returns (uint256)
    {
        return reputationScore[creator];
    }
}