import { useState } from "react";
import { useAffiliationRegistry } from "./hooks/useAffiliationRegistry";

// Proper type matching the Solidity struct
interface Declaration {
  creator: string;
  ipfsHash: string;
  stakedAmount: bigint;
  timestamp: bigint;
  challenged: boolean;
  slashed: boolean;
}

function App() {
  const { connect, declare, getDeclarations, account, connected } =
    useAffiliationRegistry();

  const [ipfsHash, setIpfsHash] = useState("");
  const [stakeAmount, setStakeAmount] = useState("0.01");
  const [status, setStatus] = useState("");
  const [declarations, setDeclarations] = useState<Declaration[]>([]);

  async function handleDeclare() {
    try {
      setStatus("Submitting declaration...");
      await declare(ipfsHash, stakeAmount);
      setStatus("Declaration submitted successfully");
      setIpfsHash("");
    } catch (err: unknown) {
      if (err instanceof Error) {
        setStatus(`Error: ${err.message}`);
      } else {
        setStatus("An unknown error occurred");
      }
    }
  }

  async function handleRead() {
    try {
      const results = await getDeclarations(account);
      setDeclarations(results as Declaration[]);
    } catch (err: unknown) {
      if (err instanceof Error) {
        setStatus(`Error: ${err.message}`);
      } else {
        setStatus("An unknown error occurred");
      }
    }
  }

  return (
    <div style={{ maxWidth: 600, margin: "60px auto", fontFamily: "monospace" }}>
      <h1>DSM — Affiliation Registry</h1>

      {!connected ? (
        <button onClick={connect}>Connect Wallet</button>
      ) : (
        <div>
          <p>Connected: {account}</p>

          <div style={{ marginTop: 24 }}>
            <h2>Declare Affiliations</h2>
            <input
              placeholder="IPFS hash of your affiliation document"
              value={ipfsHash}
              onChange={(e) => setIpfsHash(e.target.value)}
              style={{ width: "100%", marginBottom: 8, padding: 8 }}
            />
            <input
              placeholder="Stake amount (ETH)"
              value={stakeAmount}
              onChange={(e) => setStakeAmount(e.target.value)}
              style={{ width: "100%", marginBottom: 8, padding: 8 }}
            />
            <button onClick={handleDeclare}>Submit Declaration</button>
          </div>

          <div style={{ marginTop: 24 }}>
            <h2>Your Declarations</h2>
            <button onClick={handleRead}>Load my declarations</button>
            {declarations.map((d, i) => (
              <div
                key={i}
                style={{
                  marginTop: 12,
                  padding: 12,
                  border: "1px solid #ccc",
                  borderRadius: 4,
                }}
              >
                <p>IPFS: {d.ipfsHash}</p>
                <p>Stake: {d.stakedAmount.toString()} wei</p>
                <p>Challenged: {d.challenged.toString()}</p>
              </div>
            ))}
          </div>

          {status && (
            <p style={{ marginTop: 16, color: "#666" }}>{status}</p>
          )}
        </div>
      )}
    </div>
  );
}

export default App;