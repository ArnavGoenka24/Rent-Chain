# RentChain

**Rental deposit escrow on Ethereum.** The tenant's security deposit is held by a smart contract instead of the landlord. The landlord can only release it by giving a written reason, which is stored on-chain permanently, and the tenant can dispute any deduction on-chain.

Group project for the Cryptocurrency & Blockchain course, Columbia University SPS (spring 2026): Shuo Chen, Arnav Goenka, Zhenghe Fang, Zhiying Liao.

**Mock UI:** [arnavgoenka24.github.io/rentchain](https://arnavgoenka24.github.io/rentchain/) (a static design of the landlord and tenant dashboards; it is not connected to the contract)

## The problem

Security deposits are one of the most common sources of landlord-tenant disputes. The landlord holds the money and decides the deductions, reasons are often vague or undocumented, and the evidence is scattered across emails and texts. Students and young renters are hit hardest.

## How RentChain works

![RentChain flow](docs/flowchart.jpeg)

| Step | Function | Caller | What happens |
|---|---|---|---|
| 1 | `createAgreement` | Landlord | Sets tenant, monthly rent, deposit and duration. Status: **Pending** |
| 2 | `payDeposit` | Tenant | Sends the exact deposit, which is locked in the contract. Status: **Active** |
| 3 | `payRent` | Tenant | Rent goes straight to the landlord and is logged with a timestamp and a late flag |
| 4 | `deductAndRelease` | Landlord | **Core function.** Releases the deposit; a reason is required, even for a zero deduction. Deductions are stored on-chain and the rest goes back to the tenant. Status: **Completed** |
| 5 | `disputeDeduction` | Tenant | Disputes a deduction; the tenant's reason is stored next to the landlord's. Status: **Disputed** |
| 6 | `getDepositStatement` | Anyone | Full breakdown: original deposit, deductions with reasons, disputes, amount returned |

Also: `getAgreement`, `getRentPayments` (free view functions).

## Repository

```
contracts/
  RentChain.sol                 final contract (deduction reasons, disputes, deposit statement)
  RentChain_v1_prototype.sol    first prototype: agreement, deposit, rent, release
test/
  rentchain.test.js             the 13 test cases from our test plan
docs/
  index.html                    mock UI (served with GitHub Pages)
  flowchart.jpeg                landlord / contract / tenant flow
```

## Tests

The test plan covers 13 cases: 7 happy paths and 6 that must revert.

| # | Function | Checks |
|---|---|---|
| TC1-2 | deploy, `createAgreement` | contract deploys; agreement starts as Pending |
| TC3 | `createAgreement` | rejects landlord-as-tenant, zero rent, zero address |
| TC4-5 | `payDeposit` | deposit locked in escrow; rejects wrong amount and wrong caller |
| TC6-7 | `payRent` | rent reaches landlord and is logged; rejects wrong amount |
| TC8-9 | `deductAndRelease` | 2 ETH deposit, 0.5 ETH deducted, 1.5 ETH returned; **rejects an empty reason** |
| TC10-11 | `disputeDeduction` | dispute stored next to the deduction; rejects a duplicate dispute |
| TC12-13 | `getDepositStatement`, `getRentPayments` | full breakdown and payment history |

Run them on a local chain:

```bash
npm install
npm test
```

You can also deploy `contracts/RentChain.sol` in [Remix](https://remix.ethereum.org) (Remix VM) and call the functions in the order above.

## My part (Arnav Goenka)

Smart contract design and agreement logic: the contract architecture, the agreement model and its state transitions (Pending, Active, Disputed, Completed), and the design of each function.

## Tech

Solidity, Remix IDE, Ethereum (Remix VM), Node.js test runner with solc, Ganache and ethers.js, HTML/CSS mock UI
