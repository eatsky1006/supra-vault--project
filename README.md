Supra Vault Web

Config: /pool.json

Example:

```
{
  "params": {
    "rewardRatePerSec": "120000000000000000",
    "totalWeightedSupply": "500000000000000000000000",
    "periodFinish": 1924992000
  },
  "prices": {
    "svlt": 1.20,
    "reward": 0.85
  },
  "ui": {
    "defaultApy": 24,
    "minStakeWei": "0",
    "maxStakeWei": null
  }
}
```

- params.rewardRatePerSec: string BigInt, reward per second (atomic units)
- params.totalWeightedSupply: string BigInt, weighted stake total (atomic units)
- params.periodFinish: number, UNIX seconds when emissions end (optional)
- prices.svlt: number USD price
- prices.reward: number USD price
- ui.defaultApy: number fallback APY (%) shown with "est." badge if no live data
- ui.minStakeWei/ui.maxStakeWei: string BigInt bounds for inputs

APR and APY

- APR ≈ (rewardRatePerSec × secondsInYear × rewardUSD) / (totalWeightedSupply × svltUSD)
- APY = (1 + APR/365)^{365} - 1

Data cadence

- Preferred: on-chain APR using rewardRatePerSec + totalWeightedSupply + live prices
- Alternative: fetch { apr } from API, convert APR→APY
- Fallback: use ui.defaultApy; update /pool.json when conditions change. UI shows "est." badge

Embedding

- Modular staking section in fragments/staking.html; standalone page at staking.html; embedded in index.html

Development

- Static site; host /pool.json alongside for hydration


