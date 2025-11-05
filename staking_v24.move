module me::staking_v24 {
    use std::vector;
    use supra_framework::signer as s;
    use supra_framework::fungible_asset as FA;
    use supra_framework::dispatchable_fungible_asset as DFA;
    use supra_framework::object::Object;
    use supra_framework::timestamp;

    /* ----------------------
       Admin & Error Codes
       ---------------------- */
    const ADMIN: address = @me;

    const E_ALREADY_INIT: u64 = 1;
    const E_ZERO_AMOUNT: u64 = 2;
    const E_NO_ENTRY: u64 = 3;
    const E_INSUFFICIENT_STAKE: u64 = 4;
    const E_PAUSED: u64 = 5;
    const E_NOT_ADMIN: u64 = 6;
    const E_VAULT_NOT_SET: u64 = 7;
    const E_NO_PENDING: u64 = 8;
    const E_REWARD_VAULT_NOT_SET: u64 = 9;
    const E_BAD_PARAM: u64 = 10;
    const E_TOO_SOON: u64 = 11;      // claim cooldown
    const E_TOO_SMALL: u64 = 12;     // min payout
    const E_LOCKED: u64 = 13;        // withdraw lockup
    const E_NOT_VAULT_CUST: u64 = 14;
    const E_NOT_REWARD_CUST: u64 = 15;
    const E_NOT_FOUND: u64 = 16;

    // Fixed-point scaler (1e18)
    const MULTIPLIER_BASE: u128 = 1000000000000000000;

    /* ----------------------
       Storage
       ---------------------- */
    struct Entry has store {
        user: address,
        staked: u64,
        weighted_staked: u128,
        rewards_accrued: u128,
        reward_per_token_paid: u128,
        last_update_ts: u64,
        last_claim_ts: u64,
        lock_until: u64,
    }

    struct Pool has key {
        admin: address,
        paused: bool,
        entries: vector<Entry>,

        // emissions
        reward_rate: u128,
        reward_per_token_stored: u128,
        period_finish: u64,
        last_update_time: u64,
        total_weighted_supply: u128,
    }

    struct Vault has key { vault_store: Object<FA::FungibleStore> }
    struct RewardVault has key { reward_store: Object<FA::FungibleStore> }

    // Withdrawal queue (principal)
    struct PendingItem has store, drop { user: address, amount: u64 }
    struct PendingQueue has key { items: vector<PendingItem> }

    // Claim queue (rewards)
    struct ClaimItem has store, drop { user: address, amount: u64, ts: u64 }
    struct ClaimQueue has key { items: vector<ClaimItem> }

    struct Config has key {
        admin: address,
        vault_custodian: address,
        reward_custodian: address,
        min_payout: u128,          // e.g. 1_000_000 (1 SVLT @ 6 decimals)
        min_claim_interval: u64,   // e.g. 86400 (24h)
        min_lock_seconds: u64,     // e.g. 604800 (7d)
        fee_per_claim: u64,        // fixed fee (u64 atomic), default 1 SVLT = 1_000_000
    }

    struct Cap has key {}

    /* ----------------------
       Init / Admin
       ---------------------- */
    public entry fun init(admin: &signer) {
        let a = s::address_of(admin);
        assert!(a == ADMIN, E_NOT_ADMIN);
        assert!(!exists<Pool>(ADMIN), E_ALREADY_INIT);
        assert!(!exists<Config>(ADMIN), E_ALREADY_INIT);

        move_to(admin, Config {
            admin: a,
            vault_custodian: a,
            reward_custodian: a,
            min_payout: 1_000_000u128,
            min_claim_interval: 86400,
            min_lock_seconds: 604800,
            fee_per_claim: 1_000_000, // 1 SVLT (6 dp)
        });

        move_to(admin, Pool {
            admin: a,
            paused: false,
            entries: vector::empty<Entry>(),
            reward_rate: 0,
            reward_per_token_stored: 0,
            period_finish: 0,
            last_update_time: 0,
            total_weighted_supply: 0,
        });

        move_to(admin, PendingQueue { items: vector::empty<PendingItem>() });
        move_to(admin, ClaimQueue { items: vector::empty<ClaimItem>() });
        move_to(admin, Cap {});
    }

    // Set once per deploy (kept simple to avoid move_from/drop)
    public entry fun set_vault_store(admin: &signer, vault_store: Object<FA::FungibleStore>) {
        let a = s::address_of(admin);
        assert!(a == ADMIN, E_NOT_ADMIN);
        assert!(!exists<Vault>(ADMIN), E_ALREADY_INIT);
        move_to(admin, Vault { vault_store });
    }

    public entry fun set_reward_store(admin: &signer, reward_store: Object<FA::FungibleStore>) {
        let a = s::address_of(admin);
        assert!(a == ADMIN, E_NOT_ADMIN);
        assert!(!exists<RewardVault>(ADMIN), E_ALREADY_INIT);
        move_to(admin, RewardVault { reward_store });
    }

    public entry fun set_custodians(admin: &signer, vault_custodian: address, reward_custodian: address)
    acquires Config {
        let c = borrow_global_mut<Config>(ADMIN);
        assert!(s::address_of(admin) == c.admin, E_NOT_ADMIN);
        c.vault_custodian = vault_custodian;
        c.reward_custodian = reward_custodian;
    }

    public entry fun set_policy(admin: &signer, min_payout: u128, min_interval: u64) acquires Config {
        let c = borrow_global_mut<Config>(ADMIN);
        assert!(s::address_of(admin) == c.admin, E_NOT_ADMIN);
        assert!(min_payout > 0, E_BAD_PARAM);
        assert!(min_interval > 0, E_BAD_PARAM);
        c.min_payout = min_payout;
        c.min_claim_interval = min_interval;
    }

    public entry fun set_lock(admin: &signer, min_lock_seconds: u64) acquires Config {
        let c = borrow_global_mut<Config>(ADMIN);
        assert!(s::address_of(admin) == c.admin, E_NOT_ADMIN);
        assert!(min_lock_seconds > 0, E_BAD_PARAM);
        c.min_lock_seconds = min_lock_seconds;
    }

    public entry fun set_fee_per_claim(admin: &signer, fee_per_claim: u64) acquires Config {
        let c = borrow_global_mut<Config>(ADMIN);
        assert!(s::address_of(admin) == c.admin, E_NOT_ADMIN);
        c.fee_per_claim = fee_per_claim;
    }

    public entry fun set_paused(admin: &signer, paused: bool) acquires Pool {
        let p = borrow_global_mut<Pool>(ADMIN);
        assert!(s::address_of(admin) == p.admin, E_NOT_ADMIN);
        p.paused = paused;
    }

    /* ----------------------
       Custodian Funding (optional)
       ---------------------- */
    public entry fun reward_fund(reward_signer: &signer, from: Object<FA::FungibleStore>, amount: u64)
    acquires Config, RewardVault {
        let c = borrow_global<Config>(ADMIN);
        assert!(s::address_of(reward_signer) == c.reward_custodian, E_NOT_REWARD_CUST);
        assert!(exists<RewardVault>(ADMIN), E_REWARD_VAULT_NOT_SET);
        assert!(amount > 0, E_ZERO_AMOUNT);
        let rv = borrow_global<RewardVault>(ADMIN);
        let fa = DFA::withdraw(reward_signer, from, amount);
        DFA::deposit(rv.reward_store, fa);
    }

    public entry fun vault_refill(vault_signer: &signer, from: Object<FA::FungibleStore>, amount: u64)
    acquires Config, Vault {
        let c = borrow_global<Config>(ADMIN);
        assert!(s::address_of(vault_signer) == c.vault_custodian, E_NOT_VAULT_CUST);
        assert!(exists<Vault>(ADMIN), E_VAULT_NOT_SET);
        assert!(amount > 0, E_ZERO_AMOUNT);
        let v = borrow_global<Vault>(ADMIN);
        let fa = DFA::withdraw(vault_signer, from, amount);
        DFA::deposit(v.vault_store, fa);
    }

    /* ----------------------
       User Flow
       ---------------------- */
    public entry fun register(sender: &signer) acquires Pool, Config {
        let pool = borrow_global_mut<Pool>(ADMIN);
        let who = s::address_of(sender);
        let (found, _) = find_index(&pool.entries, who);
        if (!found) {
            let now = timestamp::now_seconds();
            let cfg = borrow_global<Config>(ADMIN);
            let e = Entry {
                user: who,
                staked: 0,
                weighted_staked: 0,
                rewards_accrued: 0,
                reward_per_token_paid: pool.reward_per_token_stored,
                last_update_ts: now,
                last_claim_ts: 0,
                lock_until: now + cfg.min_lock_seconds,
            };
            vector::push_back(&mut pool.entries, e);
        } else {
            let idx = find_index_unwrap(&pool.entries, who);
            let em = vector::borrow_mut<Entry>(&mut pool.entries, idx);
            em.last_update_ts = timestamp::now_seconds();
        };
    }

    public entry fun stake_fa(user: &signer, user_store: Object<FA::FungibleStore>, amount: u64)
    acquires Pool, Vault, Config {
        assert!(amount > 0, E_ZERO_AMOUNT);
        let pool = borrow_global_mut<Pool>(ADMIN);
        assert!(!pool.paused, E_PAUSED);
        assert!(exists<Vault>(ADMIN), E_VAULT_NOT_SET);

        update_reward_internal(pool);
        let who = s::address_of(user);
        let (found, idx) = find_index(&pool.entries, who);
        assert!(found, E_NO_ENTRY);

        // settle rewards up to now
        let current_rpt = reward_per_token_from_values(
            pool.reward_rate, pool.total_weighted_supply, pool.last_update_time,
            pool.reward_per_token_stored, pool.period_finish
        );

        let em = vector::borrow_mut<Entry>(&mut pool.entries, idx);
        let earned_reward = calculate_earned_with_rpt(current_rpt, em);
        em.rewards_accrued = em.rewards_accrued + earned_reward;
        em.reward_per_token_paid = pool.reward_per_token_stored;

        // move principal into vault
        let v = borrow_global<Vault>(ADMIN);
        let fa = DFA::withdraw(user, user_store, amount);
        DFA::deposit(v.vault_store, fa);

        // update totals
        let delta = u64_to_u128(amount);
        em.staked = em.staked + amount;
        em.weighted_staked = em.weighted_staked + delta;
        pool.total_weighted_supply = pool.total_weighted_supply + delta;
        em.last_update_ts = timestamp::now_seconds();

        let cfg = borrow_global<Config>(ADMIN);
        em.lock_until = em.last_update_ts + cfg.min_lock_seconds;
    }

    // Queue principal for withdrawal (no transfer here)
    public entry fun withdraw_request(user: &signer, amount: u64)
    acquires Pool, PendingQueue {
        assert!(amount > 0, E_ZERO_AMOUNT);
        let pool = borrow_global_mut<Pool>(ADMIN);
        assert!(!pool.paused, E_PAUSED);

        update_reward_internal(pool);
        let who = s::address_of(user);
        let (found, idx) = find_index(&pool.entries, who);
        assert!(found, E_NO_ENTRY);

        let now = timestamp::now_seconds();
        let em = vector::borrow_mut<Entry>(&mut pool.entries, idx);
        assert!(now >= em.lock_until, E_LOCKED);

        // settle rewards up to now
        let current_rpt = reward_per_token_from_values(
            pool.reward_rate, pool.total_weighted_supply, pool.last_update_time,
            pool.reward_per_token_stored, pool.period_finish
        );
        let earned_reward = calculate_earned_with_rpt(current_rpt, em);
        em.rewards_accrued = em.rewards_accrued + earned_reward;
        em.reward_per_token_paid = pool.reward_per_token_stored;

        assert!(em.staked >= amount, E_INSUFFICIENT_STAKE);

        let d = u64_to_u128(amount);
        em.staked = em.staked - amount;
        em.weighted_staked = em.weighted_staked - d;
        pool.total_weighted_supply = pool.total_weighted_supply - d;
        em.last_update_ts = now;

        let q = borrow_global_mut<PendingQueue>(ADMIN);
        vector::push_back(&mut q.items, PendingItem { user: who, amount });
    }

    // Queue rewards claim (no transfer here)
    public entry fun claim_request(user: &signer)
    acquires Pool, Config, ClaimQueue {
        let pool = borrow_global_mut<Pool>(ADMIN);
        assert!(!pool.paused, E_PAUSED);

        update_reward_internal(pool);
        let who = s::address_of(user);
        let (found, idx) = find_index(&pool.entries, who);
        assert!(found, E_NO_ENTRY);

        let cfg = borrow_global<Config>(ADMIN);
        let now = timestamp::now_seconds();

        let em = vector::borrow_mut<Entry>(&mut pool.entries, idx);
        // calculate total due
        let current_rpt = reward_per_token_from_values(
            pool.reward_rate, pool.total_weighted_supply, pool.last_update_time,
            pool.reward_per_token_stored, pool.period_finish
        );
        let earned_now = calculate_earned_with_rpt(current_rpt, em);
        let total_reward_u128 = em.rewards_accrued + earned_now;

        assert!(now >= em.last_claim_ts + cfg.min_claim_interval, E_TOO_SOON);
        assert!(total_reward_u128 >= cfg.min_payout, E_TOO_SMALL);
        if (total_reward_u128 == 0) { return };

        // reset accruals and enqueue
        em.rewards_accrued = 0;
        em.reward_per_token_paid = pool.reward_per_token_stored;
        em.last_update_ts = now;
        em.last_claim_ts = now;

        let amount_u64 = u128_to_u64(total_reward_u128);
        let cq = borrow_global_mut<ClaimQueue>(ADMIN);
        vector::push_back(&mut cq.items, ClaimItem { user: who, amount: amount_u64, ts: now });
    }

    /* ----------------------
       Custodian Actions
       ---------------------- */
    // Reward custodian fulfills a queued claim (pays user and fee to vault)
    public entry fun fulfill_claim_request(
        reward_signer: &signer,
        user: address,
        user_reward_store: Object<FA::FungibleStore>
    ) acquires Config, RewardVault, Vault, ClaimQueue, Pool {
        let c = borrow_global<Config>(ADMIN);
        assert!(s::address_of(reward_signer) == c.reward_custodian, E_NOT_REWARD_CUST);
        assert!(exists<RewardVault>(ADMIN), E_REWARD_VAULT_NOT_SET);
        assert!(exists<Vault>(ADMIN), E_VAULT_NOT_SET);

        // find claim item
        let cq = borrow_global_mut<ClaimQueue>(ADMIN);
        let (found, idx) = find_claim_item(&cq.items, user);
        assert!(found, E_NOT_FOUND);

        // pop the item (swap then pop)
        let last = vector::length(&cq.items) - 1;
        if (idx != last) { vector::swap(&mut cq.items, idx, last); };
        let claim = vector::pop_back(&mut cq.items);

        let amount = claim.amount;
        let fee = c.fee_per_claim;

        let rv = borrow_global<RewardVault>(ADMIN);
        let v = borrow_global<Vault>(ADMIN);

        // pay fee to vault store
        if (fee > 0) {
            let fee_fa = DFA::withdraw(reward_signer, rv.reward_store, fee);
            DFA::deposit(v.vault_store, fee_fa);
        };

        // pay user
        if (amount > 0) {
            let user_fa = DFA::withdraw(reward_signer, rv.reward_store, amount);
            DFA::deposit(user_reward_store, user_fa);
        };

        // touch pool time for freshness (no state change)
        let p = borrow_global_mut<Pool>(ADMIN);
        update_reward_internal(p);
    }

    // Vault custodian fulfills a principal withdrawal request
    public entry fun fulfill_withdraw_request(
        vault_signer: &signer,
        user: address,
        user_store: Object<FA::FungibleStore>,
        amount: u64
    ) acquires Config, Vault, PendingQueue, Pool {
        let c = borrow_global<Config>(ADMIN);
        assert!(s::address_of(vault_signer) == c.vault_custodian, E_NOT_VAULT_CUST);
        assert!(exists<Vault>(ADMIN), E_VAULT_NOT_SET);
        assert!(amount > 0, E_ZERO_AMOUNT);

        // ensure a matching pending exists
        let q = borrow_global_mut<PendingQueue>(ADMIN);
        let (found, idx) = find_pending(&q.items, user, amount);
        assert!(found, E_NO_PENDING);

        // remove pending item
        let last = vector::length(&q.items) - 1;
        if (idx != last) { vector::swap(&mut q.items, idx, last); };
        let _ = vector::pop_back(&mut q.items);

        // move principal from vault to user
        let v = borrow_global<Vault>(ADMIN);
        let fa = DFA::withdraw(vault_signer, v.vault_store, amount);
        DFA::deposit(user_store, fa);

        // touch pool time to keep accounting fresh
        let p = borrow_global_mut<Pool>(ADMIN);
        update_reward_internal(p);
    }

    /* ----------------------
       Emission Schedule
       ---------------------- */
    public entry fun notify_reward_amount(admin: &signer, reward: u128, duration: u64)
    acquires Pool {
        let p = borrow_global_mut<Pool>(ADMIN);
        assert!(s::address_of(admin) == p.admin, E_NOT_ADMIN);
        assert!(reward > 0, E_BAD_PARAM);
        assert!(duration > 0, E_BAD_PARAM);

        update_reward_internal(p);
        let now = timestamp::now_seconds();
        let dur = u64_to_u128(duration);

        if (now >= p.period_finish) {
            p.reward_rate = reward / dur;
        } else {
            let remaining = p.period_finish - now;
            let rem128 = u64_to_u128(remaining);
            let leftover = p.reward_rate * rem128;
            p.reward_rate = (reward + leftover) / dur;
        };
        p.last_update_time = now;
        p.period_finish = now + duration;
    }

    /* ----------------------
       Views
       ---------------------- */
    #[view]
    public fun staked_of(user: address): u64 acquires Pool {
        if (!exists<Pool>(ADMIN)) return 0;
        let p = borrow_global<Pool>(ADMIN);
        let (found, idx) = find_index(&p.entries, user);
        if (found) { vector::borrow<Entry>(&p.entries, idx).staked } else { 0 }
    }

    #[view]
    public fun total_staked(): u64 acquires Pool {
        if (!exists<Pool>(ADMIN)) return 0;
        let p = borrow_global<Pool>(ADMIN);
        let n = vector::length(&p.entries);
        sum_loop(&p.entries, 0, 0, n)
    }

    #[view]
    public fun reward_per_token_now(): u128 acquires Pool {
        if (!exists<Pool>(ADMIN)) return 0;
        let p = borrow_global<Pool>(ADMIN);
        reward_per_token_from_values(
            p.reward_rate, p.total_weighted_supply, p.last_update_time,
            p.reward_per_token_stored, p.period_finish
        )
    }

    #[view]
    public fun pool_stats(): (u128, u128, u128, u64, u64, u64, u64) acquires Pool {
        if (!exists<Pool>(ADMIN)) return (0,0,0,0,0,0,0);
        let p = borrow_global<Pool>(ADMIN);
        let now = timestamp::now_seconds();
        let rpt_now = reward_per_token_from_values(
            p.reward_rate, p.total_weighted_supply, p.last_update_time,
            p.reward_per_token_stored, p.period_finish
        );
        let tot_u64 = u128_to_u64(p.total_weighted_supply);
        (p.reward_rate, p.reward_per_token_stored, rpt_now, tot_u64, p.last_update_time, p.period_finish, now)
    }

    #[view]
    public fun earned_preview(user: address): u128 acquires Pool {
        if (!exists<Pool>(ADMIN)) return 0;
        let p = borrow_global<Pool>(ADMIN);
        let (found, idx) = find_index(&p.entries, user);
        if (!found) return 0;
        let e = vector::borrow<Entry>(&p.entries, idx);
        let rpt_now = reward_per_token_from_values(
            p.reward_rate, p.total_weighted_supply, p.last_update_time,
            p.reward_per_token_stored, p.period_finish
        );
        let earned_now = calculate_earned_with_rpt(rpt_now, e);
        e.rewards_accrued + earned_now
    }

    // Queue views
    #[view]
    public fun view_withdraw_requests(): vector<PendingItem> acquires PendingQueue {
        if (!exists<PendingQueue>(ADMIN)) return vector::empty<PendingItem>();
        let q = borrow_global<PendingQueue>(ADMIN);
        clone_pending(&q.items, 0, vector::length(&q.items))
    }

    #[view]
    public fun view_claim_requests(): vector<ClaimItem> acquires ClaimQueue {
        if (!exists<ClaimQueue>(ADMIN)) return vector::empty<ClaimItem>();
        let q = borrow_global<ClaimQueue>(ADMIN);
        clone_claims(&q.items, 0, vector::length(&q.items))
    }

    #[view]
    public fun view_withdrawal_amount_of(user: address): (bool, u64) acquires PendingQueue {
        if (!exists<PendingQueue>(ADMIN)) return (false, 0);
        let q = borrow_global<PendingQueue>(ADMIN);
        find_pending_amount(&q.items, user)
    }

    #[view]
    public fun view_claim_amount_of(user: address): (bool, u64) acquires ClaimQueue {
        if (!exists<ClaimQueue>(ADMIN)) return (false, 0);
        let q = borrow_global<ClaimQueue>(ADMIN);
        find_claim_amount(&q.items, user)
    }

    /* ----------------------
       Internals
       ---------------------- */
    fun update_reward_internal(p: &mut Pool) {
        let next_rpt = reward_per_token_from_values(
            p.reward_rate, p.total_weighted_supply, p.last_update_time,
            p.reward_per_token_stored, p.period_finish
        );
        p.reward_per_token_stored = next_rpt;
        p.last_update_time = last_time_applicable_from_value(p.period_finish, p.last_update_time);
    }

    fun reward_per_token_from_values(
        reward_rate: u128,
        total_weighted_supply: u128,
        last_update_time: u64,
        reward_per_token_stored: u128,
        period_finish: u64
    ): u128 {
        if (total_weighted_supply == 0) return reward_per_token_stored;
        let now = timestamp::now_seconds();
        let applicable = if (now < period_finish) { now } else { period_finish };
        if (applicable <= last_update_time) return reward_per_token_stored;
        let dt = applicable - last_update_time;
        let dt128 = u64_to_u128(dt);
        let inc = (reward_rate * dt128 * MULTIPLIER_BASE) / total_weighted_supply;
        reward_per_token_stored + inc
    }

    fun last_time_applicable_from_value(period_finish: u64, last_update_time: u64): u64 {
        let now = timestamp::now_seconds();
        let applicable = if (now < period_finish) { now } else { period_finish };
        if (applicable > last_update_time) { applicable } else { last_update_time }
    }

    fun calculate_earned_with_rpt(rpt: u128, e: &Entry): u128 {
        if (e.weighted_staked == 0) return 0;
        let paid = e.reward_per_token_paid;
        let delta = if (rpt >= paid) { rpt - paid } else { 0 };
        (e.weighted_staked * delta) / MULTIPLIER_BASE
    }

    // small, recursion-safe helpers (kept as in previous versions)
    fun u64_to_u128(x: u64): u128 { mul_u64_u128(x, 1u128) }

    fun mul_u64_u128(a: u64, b: u128): u128 {
        if (a == 0) { 0u128 } else {
            let half = a / 2;
            let rem = a % 2;
            let rec = mul_u64_u128(half, b + b);
            if (rem == 1) { rec + b } else { rec }
        }
    }

    fun u128_to_u64(x: u128): u64 {
        let max = 18446744073709551615u128; // 2^64 - 1
        let v = if (x > max) { max } else { x };
        u128_to_u64_bounded(v)
    }

    fun u128_to_u64_bounded(v: u128): u64 {
        if (v == 0u128) { 0 } else {
            let rec = u128_to_u64_bounded(v / 2u128);
            let doubled = rec + rec;
            let rem = v % 2u128;
            if (rem == 1u128) { doubled + 1 } else { doubled }
        }
    }

    /* search helpers */
    fun find_index(v: &vector<Entry>, who: address): (bool, u64) {
        find_index_loop(v, who, 0, vector::length(v))
    }
    fun find_index_loop(v: &vector<Entry>, who: address, i: u64, n: u64): (bool, u64) {
        if (i >= n) { (false, 0) } else {
            let e = vector::borrow<Entry>(v, i);
            if (e.user == who) { (true, i) } else { find_index_loop(v, who, i + 1, n) }
        }
    }
    fun find_index_unwrap(v: &vector<Entry>, who: address): u64 {
        let (_, idx) = find_index(v, who); idx
    }

    // pending withdrawals
    fun find_pending(v: &vector<PendingItem>, user: address, amount: u64): (bool, u64) {
        find_pending_loop(v, user, amount, 0, vector::length(v))
    }
    fun find_pending_loop(v: &vector<PendingItem>, user: address, amount: u64, i: u64, n: u64): (bool, u64) {
        if (i >= n) { (false, 0) } else {
            let item = vector::borrow<PendingItem>(v, i);
            if (item.user == user && item.amount == amount) { (true, i) }
            else { find_pending_loop(v, user, amount, i + 1, n) }
        }
    }
    // claim queue search by user (first match)
    fun find_claim_item(v: &vector<ClaimItem>, user: address): (bool, u64) {
        find_claim_item_loop(v, user, 0, vector::length(v))
    }
    fun find_claim_item_loop(v: &vector<ClaimItem>, user: address, i: u64, n: u64): (bool, u64) {
        if (i >= n) { (false, 0) } else {
            let it = vector::borrow<ClaimItem>(v, i);
            if (it.user == user) { (true, i) } else { find_claim_item_loop(v, user, i + 1, n) }
        }
    }

    // clone helpers for views (return copies)
    fun clone_pending(v: &vector<PendingItem>, i: u64, n: u64): vector<PendingItem> {
        if (i >= n) { vector::empty<PendingItem>() } else {
            let it = vector::borrow<PendingItem>(v, i);
            let rest = clone_pending(v, i + 1, n);
            vector::push_back(&mut rest, PendingItem { user: it.user, amount: it.amount });
            rest
        }
    }

    fun clone_claims(v: &vector<ClaimItem>, i: u64, n: u64): vector<ClaimItem> {
        if (i >= n) { vector::empty<ClaimItem>() } else {
            let it = vector::borrow<ClaimItem>(v, i);
            let rest = clone_claims(v, i + 1, n);
            vector::push_back(&mut rest, ClaimItem { user: it.user, amount: it.amount, ts: it.ts });
            rest
        }
    }

    // per-user amounts
    fun find_pending_amount(v: &vector<PendingItem>, user: address): (bool, u64) {
        find_pending_amount_loop(v, user, 0, vector::length(v))
    }
    fun find_pending_amount_loop(v: &vector<PendingItem>, user: address, i: u64, n: u64): (bool, u64) {
        if (i >= n) { (false, 0) } else {
            let it = vector::borrow<PendingItem>(v, i);
            if (it.user == user) { (true, it.amount) } else { find_pending_amount_loop(v, user, i + 1, n) }
        }
    }
    fun find_claim_amount(v: &vector<ClaimItem>, user: address): (bool, u64) {
        find_claim_amount_loop(v, user, 0, vector::length(v))
    }
    fun find_claim_amount_loop(v: &vector<ClaimItem>, user: address, i: u64, n: u64): (bool, u64) {
        if (i >= n) { (false, 0) } else {
            let it = vector::borrow<ClaimItem>(v, i);
            if (it.user == user) { (true, it.amount) } else { find_claim_amount_loop(v, user, i + 1, n) }
        }
    }

    // sum helper
    fun sum_loop(v: &vector<Entry>, i: u64, acc: u64, n: u64): u64 {
        if (i >= n) { acc } else {
            let e = vector::borrow<Entry>(v, i);
            let acc2 = acc + e.staked;
            sum_loop(v, i + 1, acc2, n)
        }
    }
}

