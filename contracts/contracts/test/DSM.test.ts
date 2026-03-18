import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { network } from "hardhat";
import { encodePacked, keccak256, parseEther, toBytes } from "viem";

function commitment(
  uphold: boolean,
  salt: `0x${string}`,
) {
  return keccak256(encodePacked(["bool", "bytes32"], [uphold, salt]));
}

describe("DSM core (ProvenanceDispute + AffiliationRegistry)", async () => {
  const { viem } = await network.connect();

  it("slashes creator stake when challenge upheld", async () => {
    const [owner, creator, challenger, juror1, juror2, juror3, juror4, juror5] =
      await viem.getWalletClients();
    const publicClient = await viem.getPublicClient();
    const testClient = await viem.getTestClient();

    const dispute = await viem.deployContract("ProvenanceDispute", [
      owner.account.address,
    ]);

    // speed up tests (commit/reveal windows)
    await dispute.write.setConfig([
      parseEther("0.001"), // min challenger stake
      parseEther("0.02"), // jurorStakeRequired
      5, // jurySize
      86_400, // commitWindow (seconds)
      86_400, // revealWindow (seconds)
      1500, // jurorRewardBps
    ]);

    // stake jurors
    const jurorStake = parseEther("0.05");
    for (const juror of [juror1, juror2, juror3, juror4, juror5]) {
      const disputeAsJuror = await viem.getContractAt(
        "ProvenanceDispute",
        dispute.address,
        { client: { wallet: juror } },
      );
      await disputeAsJuror.write.stakeAsJuror([true], { value: jurorStake });
    }

    const registry = await viem.deployContract("AffiliationRegistry", [
      owner.account.address,
      dispute.address,
    ]);
    await dispute.write.setAllowedClient([registry.address, true]);

    // creator declares with stake
    const stake = parseEther("0.02");
    const registryAsCreator = await viem.getContractAt(
      "AffiliationRegistry",
      registry.address,
      { client: { wallet: creator } },
    );
    await registryAsCreator.write.declareAffiliations(["ipfs://cid1", 20_000n], {
      value: stake,
    });

    const creatorBalBefore = await publicClient.getBalance({
      address: creator.account.address,
    });

    // challenger opens dispute through registry
    const challengerStake = parseEther("0.01");
    const registryAsChallenger = await viem.getContractAt(
      "AffiliationRegistry",
      registry.address,
      { client: { wallet: challenger } },
    );
    await registryAsChallenger.write.challengeDeclaration([
      creator.account.address,
      0n,
      "ipfs://evidence",
    ], { value: challengerStake });

    // extract disputeId from tx receipt logs is non-trivial with viem wrapper here;
    // instead read nextDisputeId-1 from contract
    const id = (await dispute.read.nextDisputeId()) - 1n;
    assert.ok(id > 0n);

    const jurors = await dispute.read.getJurors([id]);
    assert.equal(jurors.length, 5);

    // commit votes (all uphold)
    const salt = keccak256(toBytes("salt"));
    for (const juror of [juror1, juror2, juror3, juror4, juror5]) {
      const disputeAsJuror = await viem.getContractAt(
        "ProvenanceDispute",
        dispute.address,
        { client: { wallet: juror } },
      );
      await disputeAsJuror.write.commitVote([id, commitment(true, salt)]);
    }

    // advance time beyond commit window
    await testClient.increaseTime({ seconds: 86_401 });
    await testClient.mine({ blocks: 1 });

    for (const juror of [juror1, juror2, juror3, juror4, juror5]) {
      const disputeAsJuror = await viem.getContractAt(
        "ProvenanceDispute",
        dispute.address,
        { client: { wallet: juror } },
      );
      await disputeAsJuror.write.revealVote([id, true, salt]);
    }

    // advance time beyond reveal window
    await testClient.increaseTime({ seconds: 86_401 });
    await testClient.mine({ blocks: 1 });

    await dispute.write.finalize([id]);

    const decls = await registry.read.getDeclarations([creator.account.address]);
    assert.equal(decls.length, 1);
    assert.equal(decls[0].slashed, true);
    assert.equal(decls[0].stakedAmount, 0n);

    // creator should have received challenger stake back? no, upheld means challenger stake returned to challenger;
    // creator stake is sent to winner (challenger) by registry.
    const creatorBalAfter = await publicClient.getBalance({
      address: creator.account.address,
    });
    assert.ok(creatorBalAfter <= creatorBalBefore);
  });
});

