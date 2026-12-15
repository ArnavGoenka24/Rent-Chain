// Runs the 13 test cases from the RentChain test plan on a local in-memory chain.
// Usage: npm install && npm test
const fs = require("fs");
const path = require("path");
const solc = require("solc");
const ganache = require("ganache");
const { ethers } = require("ethers");

const ETH = (n) => ethers.parseEther(String(n));
let passed = 0, failed = 0;
const ok = (name, cond) => { cond ? passed++ : failed++; console.log(`${cond ? "PASS" : "FAIL"}  ${name}`); };
async function reverts(name, promise, msg) {
  try { await promise; ok(name, false); }
  catch (e) { ok(`${name}  (reverted: "${msg}")`, (e.reason || e.message || "").includes(msg)); }
}

function compile(file) {
  const source = fs.readFileSync(path.join(__dirname, "..", "contracts", file), "utf8");
  const input = { language: "Solidity", sources: { [file]: { content: source } },
    settings: { evmVersion: "paris", optimizer: { enabled: true, runs: 200 }, outputSelection: { "*": { "*": ["abi", "evm.bytecode"] } } } };
  const out = JSON.parse(solc.compile(JSON.stringify(input)));
  const errors = (out.errors || []).filter((e) => e.severity === "error");
  if (errors.length) throw new Error(errors.map((e) => e.formattedMessage).join("\n"));
  const c = out.contracts[file].RentChain;
  return { abi: c.abi, bytecode: c.evm.bytecode.object };
}

(async () => {
  // Both contracts must compile.
  compile("RentChain_v1_prototype.sol");
  const { abi, bytecode } = compile("RentChain.sol");

  const provider = new ethers.BrowserProvider(ganache.provider({ logging: { quiet: true }, wallet: { totalAccounts: 3, defaultBalance: 100 } }), undefined, { cacheTimeout: -1 });
  const [landlord, tenant, stranger] = await Promise.all([0, 1, 2].map((i) => provider.getSigner(i)));
  const T = await tenant.getAddress();

  // TC1 Deploy
  const contract = await new ethers.ContractFactory(abi, bytecode, landlord).deploy();
  await contract.waitForDeployment();
  const L = contract.connect(landlord), Tn = contract.connect(tenant), S = contract.connect(stranger);
  ok("TC1  deploy, agreementCount = 0", (await contract.agreementCount()) === 0n);

  // TC2 createAgreement
  await (await L.createAgreement(T, ETH(1), ETH(2), 12)).wait();
  ok("TC2  createAgreement, status = Pending", Number((await contract.getAgreement(1)).status) === 0);

  // TC3 invalid inputs
  await reverts("TC3a landlord as tenant", L.createAgreement.staticCall(await landlord.getAddress(), ETH(1), ETH(2), 12), "Landlord and tenant cannot be the same person");
  await reverts("TC3b rent = 0", L.createAgreement.staticCall(T, 0, ETH(2), 12), "Monthly rent must be greater than zero");
  await reverts("TC3c zero address", L.createAgreement.staticCall(ethers.ZeroAddress, ETH(1), ETH(2), 12), "Tenant address is not valid");

  // TC4 payDeposit
  await (await Tn.payDeposit(1, { value: ETH(2) })).wait();
  let a = await contract.getAgreement(1);
  ok("TC4  payDeposit, status = Active, 2 ETH in escrow", Number(a.status) === 1 && a.depositBalance === ETH(2) && a.startDate > 0n);

  // TC5 wrong amount / wrong caller (on a second agreement)
  await (await L.createAgreement(T, ETH(1), ETH(2), 12)).wait();
  await reverts("TC5a wrong deposit amount", Tn.payDeposit.staticCall(2, { value: ETH(1) }), "The amount sent does not match the required deposit");
  await reverts("TC5b caller is not the tenant", S.payDeposit.staticCall(2, { value: ETH(2) }), "Only the tenant can call this function");

  // TC6 payRent
  const before = await provider.getBalance(await landlord.getAddress());
  await (await Tn.payRent(1, { value: ETH(1) })).wait();
  const after = await provider.getBalance(await landlord.getAddress());
  const pays = await contract.getRentPayments(1);
  ok("TC6  payRent, 1 ETH to landlord, logged on time", after - before === ETH(1) && pays.length === 1 && pays[0].late === false);

  // TC7 wrong rent amount
  await reverts("TC7  wrong rent amount", Tn.payRent.staticCall(1, { value: ETH(0.5) }), "The amount sent does not match the monthly rent");

  // TC9 empty reason (run before TC8 while agreement 1 is still active)
  await reverts("TC9  empty deduction reason", L.deductAndRelease.staticCall(1, ETH(0.5), ""), "A reason must be provided for any deduction");

  // TC8 deductAndRelease
  const tBefore = await provider.getBalance(T);
  await (await L.deductAndRelease(1, ETH(0.5), "Damage to bathroom tiles")).wait();
  const tAfter = await provider.getBalance(T);
  a = await contract.getAgreement(1);
  let st = await contract.getDepositStatement(1);
  ok("TC8  deductAndRelease, 1.5 ETH back to tenant, status = Completed",
     Number(a.status) === 3 && a.depositBalance === 0n && st.totalDeducted === ETH(0.5) && st.returnedToTenant === ETH(1.5) && tAfter - tBefore === ETH(1.5));

  // TC10 disputeDeduction (agreement 2)
  await (await Tn.payDeposit(2, { value: ETH(2) })).wait();
  await (await L.deductAndRelease(2, ETH(0.5), "Damage to bathroom tiles")).wait();
  await (await Tn.disputeDeduction(2, 0, "Tiles were already damaged before move-in, landlord has no proof")).wait();
  st = await contract.getDepositStatement(2);
  ok("TC10 disputeDeduction, status = Disputed, both reasons stored",
     Number((await contract.getAgreement(2)).status) === 2 && st.allDeductions[0].disputed === true &&
     st.allDeductions[0].reason === "Damage to bathroom tiles" && st.allDeductions[0].disputeReason.startsWith("Tiles were already damaged"));

  // TC11 duplicate dispute
  await reverts("TC11 duplicate dispute", Tn.disputeDeduction.staticCall(2, 0, "I still disagree with this deduction"), "This deduction has already been disputed");

  // TC12 getDepositStatement
  st = await contract.getDepositStatement(1);
  ok("TC12 getDepositStatement", st.originalDeposit === ETH(2) && st.totalDeducted === ETH(0.5) && st.returnedToTenant === ETH(1.5) &&
     st.currentBalance === 0n && st.allDeductions.length === 1 && st.allDeductions[0].disputed === false);

  // TC13 getRentPayments
  const p = await contract.getRentPayments(1);
  ok("TC13 getRentPayments", p.length === 1 && p[0].amount === ETH(1) && p[0].timestamp > 0n && p[0].late === false);

  console.log(`\n${passed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})().catch((e) => { console.error(e); process.exit(1); });
