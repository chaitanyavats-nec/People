import { buildModule } from "@nomicfoundation/hardhat-ignition/modules";

const AffiliationRegistryModule = buildModule("AffiliationRegistryModule", (m) => {
  const owner = m.getAccount(0);
  const disputeHub = m.contract("ProvenanceDispute", [owner]);
  const affiliationRegistry = m.contract("AffiliationRegistry", [owner, disputeHub]);
  return { affiliationRegistry };
});

export default AffiliationRegistryModule;