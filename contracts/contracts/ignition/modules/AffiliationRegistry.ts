import { buildModule } from "@nomicfoundation/hardhat-ignition/modules";

const AffiliationRegistryModule = buildModule("AffiliationRegistryModule", (m) => {
  const affiliationRegistry = m.contract("AffiliationRegistry");
  return { affiliationRegistry };
});

export default AffiliationRegistryModule;