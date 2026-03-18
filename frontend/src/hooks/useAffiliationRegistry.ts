import { useState } from "react";
import { ethers } from "ethers";
import AffiliationRegistryABI from "../contracts/AffiliationRegistry.json";

const CONTRACT_ADDRESS = "0x5FbDB2315678afecb367f032d93F642f64180aa3";

export function useAffiliationRegistry() {
  const [contract, setContract] = useState<ethers.Contract | null>(null);
  const [account, setAccount] = useState<string>("");
  const [connected, setConnected] = useState(false);

  async function connect() {
    if (!window.ethereum) {
      alert("Please install MetaMask to use DSM");
      return;
    }

    const provider = new ethers.BrowserProvider(window.ethereum);
    const accounts = await provider.send("eth_requestAccounts", []);
    const signer = await provider.getSigner();

    const registryContract = new ethers.Contract(
      CONTRACT_ADDRESS,
      AffiliationRegistryABI.abi,
      signer
    );

    setContract(registryContract);
    setAccount(accounts[0] as string);
    setConnected(true);
  }

  async function declare(ipfsHash: string, stakeAmount: string) {
    if (!contract) return;

    const tx = await contract.declare(ipfsHash, {
      value: ethers.parseEther(stakeAmount),
    });

    await tx.wait();
    return tx;
  }

  async function getDeclarations(creatorAddress: string) {
    if (!contract) return [];
    return await contract.getDeclarations(creatorAddress);
  }

  return { connect, declare, getDeclarations, account, connected };
}