/*
  Supra Vault — Unified Config Loader (v24)
  -----------------------------------------
  Purpose:
  - Load chain and pool configuration files dynamically with safe fallbacks.
  - Provide safe getters for staking UI & bot scripts.
  - Normalize FA, decimals, module, APY, roles, and function mappings.
*/

export const ConfigV24 = (() => {
  const state = {
    chain: null,
    pool: null,
    ready: false
  };

  // --- Loaders (with fallbacks) ---
  async function loadJSON(path) {
    const res = await fetch(path, { cache: "no-store" });
    if (!res.ok) throw new Error(`Failed to load ${path}`);
    return res.json();
  }
  async function tryLoad(paths) {
    for (const p of paths) {
      try { return await loadJSON(p); } catch {}
    }
    throw new Error(`Failed to load ${paths.join(" or ")}`);
  }

  async function loadAll() {
    const [chain, pool] = await Promise.all([
      tryLoad(["./chain_v24.json", "./chain.json"]),
      tryLoad(["./pool_v24.json", "./pool.json"])
    ]);
    state.chain = chain;
    state.pool = pool;
    state.ready = true;
    console.log("[ConfigV24] loaded", { chain, pool });
    return state;
  }

  // --- Helpers / Normalizers ---
  function normalize0x(s) {
    if (!s) return s;
    s = String(s).trim();
    return s.startsWith("0x") ? s : ("0x" + s);
  }

  // --- Core getters ---
  function getFA() {
    return (
      state.chain?.svlt?.fa_metadata ||
      state.chain?.svlt?.fa_metadata_addr ||
      state.chain?.svlt?.address ||
      state.chain?.staking?.fa_metadata ||
      // fallback to known SVLT FA root
      "0x2a0f3e6fb5d0f25c0d75cc4ffb93ace26757939fd4aa497c7f1dbaff7e3c6358"
    );
  }

  function getCoinType() {
    return (
      state.chain?.svlt?.coin_type ||
      state.chain?.staking?.coin_type ||
      // fallback to known SVLT coin type
      "0x2a0f3e6fb5d0f25c0d75cc4ffb93ace26757939fd4aa497c7f1dbaff7e3c6358::svlt::SVLT"
    );
  }

  function getDecimals() {
    return Number(state.chain?.svlt?.decimals ?? 6);
  }

  function getModule() {
    const st = state.chain?.staking || {};
    return {
      addr: st.module_addr || "",
      name: st.module_name || "",
      // public function map for UI (user-facing)
      functions: {
        register: st.fn_register || "register",
        stake: st.fn_stake || "stake_fa",
        withdraw: st.fn_withdraw_request || "withdraw_request",
        claimUser: st.fn_claim_user || "claim_request"
      },
      // full function map (admin/custodian/tools)
      admin: {
        notify: st.fn_notify || "notify_reward_amount",
        setPaused: st.fn_set_paused || "set_paused",
        setPolicy: st.fn_set_policy || "set_policy",
        setLock: st.fn_set_lock || "set_lock",
        setFee: st.fn_set_fee || "set_fee_per_claim",
        setCustodians: st.fn_set_cust || "set_custodians",
        setVaultStore: st.fn_set_vault_store || "set_vault_store",
        setRewardStore: st.fn_set_reward_store || "set_reward_store",
        rewardFund: st.fn_reward_fund || "reward_fund",
        vaultRefill: st.fn_vault_refill || "vault_refill",
        fulfillClaim: st.fn_fulfill_claim || "fulfill_claim_request",
        fulfillWithdraw: st.fn_fulfill_withdraw || "fulfill_withdraw_request"
      }
    };
  }

  function getBuyUrl() {
    // Prefer pool.json → ui.priceLink, else default to SVLT (not SupraCoin)
    return (
      state.pool?.ui?.priceLink ||
      "https://app.atmos.ag/en/swap?sellToken=0x9176f70f125199a3e3d5549ce795a8e906eed75901d535ded623802f15ae3637%3A%3Acdp_multi%3A%3ACASH&buyToken=0x2a0f3e6fb5d0f25c0d75cc4ffb93ace26757939fd4aa497c7f1dbaff7e3c6358%3A%3Asvlt%3A%3ASVLT"
    );
  }

  function getPoolParams() {
    return state.pool?.params || {};
  }

  function getUITheme() {
    return state.pool?.ui?.theme || { primary: "#9b5cff", accent: "#cbb8ff" };
  }

  function getApyFallback() {
    const ui = state.pool?.ui || {};
    return Number(ui.fallbackApyPercent ?? 10.0);
  }

  function getMinStake() {
    const p = state.pool?.params || {};
    const wei = BigInt(p.minStakeWei ?? "1000000");
    return Number(wei) / 1e6;
  }

  // --- Roles / Network ---
  function getRoles(account) {
    const st = state.chain?.staking || {};
    const me = (account || "").toLowerCase();
    const admin = String(st.admin || "").toLowerCase();
    const vault = String(st.vault_custodian || "").toLowerCase();
    const reward = String(st.reward_custodian || "").toLowerCase();
    return {
      isAdmin: !!me && me === admin,
      isVaultCustodian: !!me && me === vault,
      isRewardCustodian: !!me && me === reward,
      admin,
      vaultCustodian: vault,
      rewardCustodian: reward
    };
  }

  function expectedChainIds() {
    const ids = [];
    const c = state.chain || {};
    if (c.expected_chain_ids && Array.isArray(c.expected_chain_ids)) {
      for (const x of c.expected_chain_ids) ids.push(String(x));
    }
    if (c.expected_chain_id != null) {
      const single = String(c.expected_chain_id);
      if (!ids.includes(single)) ids.push(single);
    }
    return ids;
  }

  function isCorrectNetwork(chainId) {
    const expected = expectedChainIds();
    if (!expected.length) return true; // nothing to compare against
    const current = chainId == null ? null : String(chainId);
    return expected.includes(current);
  }

  // --- Unified getters (for HTML / bots / CLI) ---
  return {
    state,
    loadAll,
    // token / FA info
    getFA,
    getCoinType,
    getDecimals,
    // module + function names
    getModule,
    // UI helpers
    getBuyUrl,
    getPoolParams,
    getUITheme,
    getApyFallback,
    getMinStake,
    // roles & network
    getRoles,
    expectedChainIds,
    isCorrectNetwork,
    // util (exported in case you need it elsewhere)
    normalize0x: normalize0x
  };
})();
