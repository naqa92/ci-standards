import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { expressions } from "./expressions.mjs";

const workflow = JSON.parse(readFileSync(0, "utf8"));
const call = workflow.on.workflow_call;
const [jobName, job] = Object.entries(workflow.jobs)[0];
const defaults = Object.fromEntries(Object.entries(call.inputs).map(([key, spec]) => [key, spec.default]));
const ownRepo = "naqa92/ci-standards";
const fork = "example-org/ci-standards";
const appRepo = "example/app";
const guard = job.steps.find((step) => step.if?.includes("github.repository"));
const validation = job.steps.find((step) => step.if?.includes("inputs.language") && step.run);
const findStep = (id) => job.steps.find((step) => step.id === id);
const failOnFindings = job.steps.at(-1);

function decision(step, { inputs, steps, repository = appRepo, cancelled = false } = {}) {
  const { evaluate } = expressions({ ...defaults, ...inputs }, steps ?? {}, { repository },
    { cancelled: () => cancelled });
  const condition = (step.if ?? "true").replace(/^\$\{\{\s*|\s*\}\}$/g, "");
  return Boolean(evaluate(condition));
}

function run(step, env = {}) {
  const command = spawnSync("bash", ["-eo", "pipefail", "-c", step.run], {
    env: { ...process.env, ...env }, encoding: "utf8",
  });
  assert.ifError(command.error);
  assert.equal(command.signal, null);
  return command.status;
}

assert.equal(decision(guard), false, "une app avec les contrôles par défaut doit être acceptée");
for (const input of ["fail-on-findings", "check-release"]) {
  const inputs = { [input]: false };
  assert.equal(decision(guard, { repository: ownRepo, inputs }), false, `self-test source : ${input}`);
  assert.equal(decision(guard, { repository: fork, inputs }), true, `copie externe : ${input}`);
  assert.equal(decision(guard, { inputs }), true, `une app ne peut désactiver ${input}`);
}
assert.equal(run(guard), 1, "désactiver un contrôle hors self-test doit faire échouer le job");

for (const language of ["", "python", "node", "go", "rust", "dotnet"]) {
  assert.equal(decision(validation, { inputs: { language } }), false, `langage admis : ${language}`);
}
assert.equal(decision(validation, { inputs: { language: "ruby" } }), true, "langage inconnu à refuser");
assert.equal(run(validation), 1, "un langage inconnu doit faire échouer le job");

for (const [id, prerequisite] of [
  ["version", "checkout"], ["jactionlint", "checkout"], ["restore", "jactionlint"],
  ["judges", "restore"], ["verdict", "restore"], ["python", "checkout"], ["node", "checkout"], ["go", "checkout"], ["rust", "checkout"],
  ["dotnet", "checkout"],
]) {
  const step = findStep(id);
  const inputs = { language: id };
  const success = { [prerequisite]: { outcome: "success" } };
  const failure = { [prerequisite]: { outcome: "failure" } };
  assert.equal(decision(step, { inputs, steps: success }), true, `${id} : prérequis réussi`);
  assert.equal(decision(step, { inputs, steps: failure }), false, `${id} : prérequis en échec`);
  assert.equal(decision(step, { inputs, steps: success, cancelled: true }), false, `${id} : job annulé`);
}
for (const [language, python, node, go, rust, dotnet] of [
  ["python", true, false, false, false, false], ["node", false, true, false, false, false], ["go", false, false, true, false, false],
  ["rust", false, false, false, true, false], ["dotnet", false, false, false, false, true], ["", false, false, false, false, false],
]) {
  const context = { inputs: { language }, steps: { checkout: { outcome: "success" } } };
  assert.equal(decision(findStep("python"), context), python, `choix du lint Python : ${language}`);
  assert.equal(decision(findStep("node"), context), node, `choix du lint Node : ${language}`);
  assert.equal(decision(findStep("go"), context), go, `choix du lint Go : ${language}`);
  assert.equal(decision(findStep("rust"), context), rust, `choix du lint Rust : ${language}`);
  assert.equal(decision(findStep("dotnet"), context), dotnet, `choix du lint C# : ${language}`);
}

const directory = mkdtempSync(join(tmpdir(), "checks-restore-"));
try {
  assert.equal(run(findStep("restore"), { APP_DIR: directory }), 0, "app sans fixture");
  assert.equal(existsSync(join(directory, ".github")), false);
  mkdirSync(join(directory, ".github"));
  mkdirSync(join(directory, "github"));
  writeFileSync(join(directory, "github", "fixture"), "contenu de la fixture");
  assert.equal(run(findStep("restore"), { APP_DIR: directory }), 0, "app avec .github existant");
  assert.equal(existsSync(join(directory, ".github", "github")), false, "préserver .github");
  assert.equal(existsSync(join(directory, "github", "fixture")), true, "préserver la fixture");
  rmSync(join(directory, ".github"), { recursive: true });
  assert.equal(run(findStep("restore"), { APP_DIR: directory }), 0, "restaurer le dossier de la fixture");
  assert.equal(readFileSync(join(directory, ".github", "fixture"), "utf8"), "contenu de la fixture");
} finally {
  rmSync(directory, { recursive: true, force: true });
}

const findings = (value) => ({ outputs: { findings: value } });
for (const [scan, python, node, go, rust, dotnet, judges, lint, conformance, blocked] of [
  ["false", "", "", "", "", "", "success", "", "false", false],
  ["false", "false", "", "", "", "", "success", "false", "false", false],
  ["false", "", "false", "", "", "", "success", "false", "false", false],
  ["false", "", "", "false", "", "", "success", "false", "false", false],
  ["false", "", "", "", "false", "", "success", "false", "false", false],
  ["true", "false", "", "", "", "", "success", "false", "false", true],
  ["false", "true", "", "", "", "", "success", "true", "false", true],
  ["false", "", "true", "", "", "", "success", "true", "false", true],
  ["false", "", "", "true", "", "", "success", "true", "false", true],
  ["false", "", "", "", "true", "", "success", "true", "false", true],
  ["false", "", "", "", "", "false", "success", "false", "false", false],
  ["false", "", "", "", "", "true", "success", "true", "false", true],
  ["false", "", "", "", "", "", "failure", "", "true", true],
]) {
  const label = `secrets=${scan}, python=${python}, node=${node}, go=${go}, rust=${rust}, dotnet=${dotnet}, conformité=${judges}`;
  const verdict = findStep("verdict");
  const { render: renderEnv } = expressions(defaults, { judges: { outcome: judges } }, {});
  const verdictCode = run(verdict, { JUDGES: renderEnv(verdict.env.JUDGES) });
  assert.equal(verdictCode, judges === "failure" ? 1 : 0, label);
  const steps = {
    scan: findings(scan), python: findings(python), node: findings(node), go: findings(go), rust: findings(rust), dotnet: findings(dotnet),
    verdict: { outcome: verdictCode === 0 ? "success" : "failure" },
  };
  const { render } = expressions(defaults, steps, {});
  const outputs = Object.fromEntries(["lint-findings", "conformance-findings"].map((key) => [key, render(job.outputs[key])]));
  const caller = expressions(defaults, {}, {}, { jobs: { [jobName]: { outputs } } });
  assert.equal(caller.render(call.outputs["lint-findings"].value), lint, label);
  assert.equal(caller.render(call.outputs["conformance-findings"].value), conformance, label);
  assert.equal(decision(failOnFindings, { steps }), blocked, label);
  assert.equal(decision(failOnFindings, { steps, inputs: { "fail-on-findings": false } }), false, label);
}
assert.equal(run(failOnFindings), 1, "un finding doit faire échouer le job");
