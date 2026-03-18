import { buildModule } from "@nomicfoundation/hardhat-ignition/modules";

const DSMCoreModule = buildModule("DSMCoreModule", (m) => {
  const owner = m.getAccount(0);

  const disputeHub = m.contract("ProvenanceDispute", [owner]);

  const affiliationRegistry = m.contract("AffiliationRegistry", [owner, disputeHub]);
  const fundingDisclosure = m.contract("FundingDisclosure", [owner, disputeHub]);
  const sourceIntegrity = m.contract("SourceIntegrity", [owner, disputeHub]);

  // optional/oracle contracts
  const legalThreatRegistry = m.contract("LegalThreatRegistry", [owner]);
  const sourceConcentrationOracle = m.contract("SourceConcentrationOracleAnchor", [
    owner,
    m.getAccount(1), // oracle (change after deploy)
  ]);
  const coverageTaxonomy = m.contract("CoveragePatternTaxonomy", [owner]);

  const nodeRegistry = m.contract("NodeOperatorRegistry", [owner, disputeHub]);

  const treasury = m.contract("SubscriptionTreasury", [
    owner,
    {
      protocolMaintenance: 2000,
      creatorRewards: 4000,
      nodeOperatorRewards: 2000,
      communityGrants: 1500,
      subsidyFund: 500,
    },
  ]);

  const forkRights = m.contract("ForkRightsDataPortability", [owner, nodeRegistry, ""]);

  const complaintRegistry = m.contract("CoordinatedComplaintRegistry", [
    owner,
    disputeHub,
    m.getAccount(1), // pattern oracle (backend)
  ]);

  return {
    disputeHub,
    affiliationRegistry,
    fundingDisclosure,
    sourceIntegrity,
    complaintRegistry,
    legalThreatRegistry,
    sourceConcentrationOracle,
    coverageTaxonomy,
    nodeRegistry,
    treasury,
    forkRights,
  };
});

export default DSMCoreModule;

