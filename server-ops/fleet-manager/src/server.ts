// Entry point (NET-28, NET-29): `npm start` runs FleetManager; `--role agent` runs the FleetAgent of a game host
// (04 s9.1: one codebase). Configuration is the environment (server-ops/RUNBOOK.md); a bad one exits 2.
const at = process.argv.indexOf("--role");
const role = at < 0 ? "manager" : process.argv[at + 1];
if (role === "agent") await (await import("./agent/main.ts")).main();
else if (role === "manager") await import("./manager.ts");
else {
  console.error("fleet-manager: --role is manager (default) or agent");
  process.exit(2);
}
