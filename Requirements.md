# 🧱 Supra Vault Frontend — Requirements

### Overview
The **Supra Vault Frontend** is a decentralized web interface designed to interact with the **$SVLT staking smart contract** on the **Supra Network**.  
It allows users to connect their wallet, stake and withdraw tokens, view rewards, and monitor live vault statistics — all through a clean, responsive UI.

---

## ⚙️ Core Objectives
1. Enable seamless wallet connection via **StarKey Wallet** (Supra Wallet).
2. Allow users to **stake**, **withdraw**, and **claim rewards** directly from the front end.
3. Display live, on-chain statistics such as **total staked**, **user rewards**, and **vault TVL**.
4. Implement a **responsive, Supra-themed** user interface aligned with the design of [supravault.live](https://supravault.live).
5. Ensure all displayed data is fetched from the **Supra blockchain**, with no static or placeholder values.

---

## 🧩 Technical Requirements

### 1. Wallet Integration
- Integrate **StarKey Wallet** for user authentication.
- Detect wallet connection and display truncated address.
- Show current **SVLT balance** after connection.
- “Connect Wallet” → switches to “Connected” state on success.

### 2. Staking Functions
Frontend must integrate the following contract functions:
| Function | Purpose |
|-----------|----------|
| `register()` | Registers a new user/store ID |
| `stake_fa()` | Stakes the specified SVLT amount |
| `withdraw_request()` | Requests withdrawal after the lock period |
| `claim()` | Claims earned staking rewards |

Each transaction should trigger:
- Loading / confirmation modal  
- Success or error feedback message

### 3. Data Display (Read Functions)
Read-only calls should display:
- **Total Staked SVLT:** `total_staked()`  
- **User’s Staked Balance**  
- **Pending Rewards**  
- **Vault APY and TVL** (from `pool.json`)  
- **Last Claim Date** (if applicable)

---

## 🗂️ Configuration Files

### `chain.json`
Defines blockchain and module connectivity:
```json
{
  "staking_module": "0xd1c64ad544a0fe534f4e2641a4515b6a0629b26c29f36d6423014b192b7abee3::staking_v24",
  "token_address": "0x2a0f3e6fb5d0f25c0d75cc4ffb93ace26757939fd4aa497c7f1dbaff7e3c6358",
  "symbol": "SVLT",
  "decimals": 6
}
