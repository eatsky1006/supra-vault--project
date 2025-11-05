// server.js — SVLT views-only proxy using Supra REST /rpc/v1/view
const express = require("express");
const cors = require("cors");
const http = require("node:https");

// ---- CONFIG ----
const PORT = process.env.PORT || 8787;
// Set this in your shell for mainnet/testnet, e.g.:
//   PowerShell: $env:RPC_URL="https://rpc.supra.com/"; npm start
//   CMD:        set RPC_URL=https://rpc-testnet.supra.com/ && npm start
const RPC_URL = (process.env.RPC_URL || "https://rpc.supra.com/").replace(/\/+$/, "");

// Your module + functions (from staking_v24)
const MOD_ADDR = "0xd1c64ad544a0fe534f4e2641a4515b6a0629b26c29f36d6423014b192b7abee3";
const MOD_NAME = "staking_v24";
const FN = (n) => `${MOD_ADDR}::${MOD_NAME}::${n}`;

// Helper: tiny HTTPS POST
function postJSON(url, body) {
  return new Promise((resolve, reject) => {
    const u = new URL(url);
    const data = Buffer.from(JSON.stringify(body));
    const req = http.request(
      {
        hostname: u.hostname,
        port: u.port || 443,
        path: u.pathname,
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "Accept": "application/json",
          "Content-Length": data.length,
        },
      },
      (res) => {
        let buf = "";
        res.on("data", (c) => (buf += c));
        res.on("end", () => {
          try {
            const json = buf ? JSON.parse(buf) : null;
            if (res.statusCode >= 200 && res.statusCode < 300) {
              resolve(json);
            } else {
              reject(new Error(`HTTP ${res.statusCode}: ${buf}`));
            }
          } catch (e) {
            reject(new Error(`Bad JSON from RPC: ${e?.message || e}`));
          }
        });
      }
    );
    req.on("error", reject);
    req.write(data);
    req.end();
  });
}

// Whitelist allowed view fns (security: views only)
const ALLOWED = new Set([
  "total_staked",
  "staked_of",
  "earned_preview",
  "reward_per_token_now",
  "pool_stats",
  // queues (if you show them later):
  "view_withdraw_requests",
  "view_claim_requests",
  "view_withdrawal_amount_of",
  "view_claim_amount_of",
]);

// ---- APP ----
const app = express();
app.use(cors());
app.use(express.json({ limit: "64kb" }));

// Serve your existing staking.html (optional; or keep your static server)
app.get("/", (_req, res) =>
  res
    .type("html")
    .send(
      `<html><body style="font-family:system-ui;background:#0b0b0f;color:#fff;padding:16px">
<h2>SVLT Views-Only Proxy</h2>
<p>Open your real dashboard file. Proxy is running.</p>
<ul><li>/api/health</li><li>/api/rpc</li><li>/api/view?fn=FULL_FN&args=a,b</li></ul>
</body></html>`
    )
);

app.get("/api/health", (_req, res) => res.json({ ok: true }));
app.get("/api/rpc", (_req, res) => res.json({ ok: true, rpc: RPC_URL }));

// Core: generic view proxy
app.get("/api/view", async (req, res) => {
  try {
    const fullFn = String(req.query.fn || "");
    const rawArgs = String(req.query.args || "").trim();
    const args = rawArgs ? rawArgs.split(",").map((s) => s.trim()) : [];

    // Safety: only allow our module + allowed fns
    if (!fullFn.includes("::")) return res.status(400).json({ ok: false, error: "Bad function id" });
    const [addr, mod, fn] = fullFn.split("::");
    if (addr.toLowerCase() !== MOD_ADDR.toLowerCase() || mod !== MOD_NAME || !ALLOWED.has(fn)) {
      return res.status(403).json({ ok: false, error: "Function not allowed" });
    }

    // Build View payload per Supra docs (/rpc/v1/view)
    // Body shape: { function: "0x..::module::fn", type_arguments: [], arguments: [] }
    const body = {
      function: fullFn,
      type_arguments: [],
      arguments: args, // address params can be plain "0x..." strings
    };

    const out = await postJSON(`${RPC_URL}/rpc/v1/view`, body);
    // Supra returns the Move value(s). Pass through to frontend.
    return res.json({ ok: true, result: out });
  } catch (e) {
    return res.status(500).json({ ok: false, error: e?.message || String(e) });
  }
});

app.listen(PORT, () => {
  console.log(`SVLT views-only proxy at http://localhost:${PORT}  (RPC: ${RPC_URL})`);
});

