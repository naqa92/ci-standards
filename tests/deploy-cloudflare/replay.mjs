import { spawnSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { runInNewContext } from "node:vm";

const [work, fixture, eventName, ref, dryRun, databases] = process.argv.slice(2);
const workflow = JSON.parse(readFileSync(join(work, "workflow.json"), "utf8"));
const github = { event_name: eventName, ref, repository: "fixture/worker" };
const canPublish = eventName === "push" && ref === "refs/heads/main" && dryRun === "false";
const inputDefinitions = workflow.on.workflow_call.inputs ?? {};
const inputs = {
  ...Object.fromEntries(Object.entries(inputDefinitions).map(([name, spec]) => [name, spec.default])),
  "working-directory": fixture,
  "dry-run": dryRun === "true",
  "d1-databases": databases ?? "11111111-1111-4111-8111-111111111111\n22222222-2222-4222-8222-222222222222",
  "worker-name": canPublish ? "worker-release" : "worker-fixture",
  project: "projet-fixture",
  status: "active",
};
const secrets = canPublish
  ? { CLOUDFLARE_API_TOKEN: "fixture-token", CLOUDFLARE_ACCOUNT_ID: "a".repeat(32) }
  : { CLOUDFLARE_API_TOKEN: "", CLOUDFLARE_ACCOUNT_ID: "" };
const steps = {};
const workspace = join(work, "repo");
const runner = { temp: work };

function evaluate(expression, env) {
  // Les références GitHub autorisent le tiret dans un nom de propriété.
  const source = expression.replace(/\b(inputs|steps)\.([\w-]+)/g, (_, object, key) =>
    `${object}[${JSON.stringify(key)}]`);
  return runInNewContext(source, {
    github, inputs, secrets, steps, env, runner, always: () => true, success: () => true,
  }, { timeout: 100 });
}

function interpolate(value, env) {
  return String(value ?? "").replace(/\$\{\{\s*(.*?)\s*\}\}/g,
    (_, expression) => String(evaluate(expression, env) ?? ""));
}

function enabled(condition, env) {
  return !condition || Boolean(evaluate(
    String(condition).trim().replace(/^\$\{\{\s*|\s*\}\}$/g, ""), env));
}

function variables(definition, inherited) {
  return Object.fromEntries(Object.entries(definition ?? {}).map(
    ([name, value]) => [name, interpolate(value, inherited)]));
}

let cloudflareSteps = 0;
for (const job of Object.values(workflow.jobs)) {
  const relevant = (job.steps ?? []).filter((step) => /\bcf\b/.test(step.run ?? "") &&
    /\b(deploy|migrations|workers|schema|tags)\b/.test(step.run));
  cloudflareSteps += relevant.length;
  const jobEnv = { ...variables(workflow.env, {}), ...variables(job.env, {}) };
  if (!enabled(job.if, jobEnv)) continue;

  for (const step of relevant) {
    if (!enabled(step.if, jobEnv)) continue;
    const output = join(work, "output");
    const persisted = join(work, "environment");
    writeFileSync(output, "");
    writeFileSync(persisted, "");
    const env = { ...jobEnv, ...variables(step.env, jobEnv) };
    const directory = step["working-directory"] ?? job.defaults?.run?.["working-directory"]
      ?? workflow.defaults?.run?.["working-directory"] ?? ".";
    const result = spawnSync("bash", ["-eo", "pipefail", "-c", interpolate(step.run, env)], {
      cwd: resolve(workspace, interpolate(directory, env)),
      env: {
        ...process.env, ...env, GITHUB_OUTPUT: output, GITHUB_ENV: persisted,
        GITHUB_WORKSPACE: workspace, RUNNER_TEMP: work, GITHUB_EVENT_NAME: eventName,
        GITHUB_REF: ref, GITHUB_REPOSITORY: github.repository,
      },
      stdio: "inherit",
    });
    if (result.error) throw result.error;
    if (result.status !== 0) process.exit(1);
    const entries = (file) => readFileSync(file, "utf8").trimEnd().split("\n")
      .filter((line) => line.includes("=")).map((line) => {
        const separator = line.indexOf("=");
        return [line.slice(0, separator), line.slice(separator + 1)];
      });
    if (step.id) steps[step.id] = { outputs: Object.fromEntries(entries(output)) };
    Object.assign(jobEnv, Object.fromEntries(entries(persisted)));
  }
}

if (cloudflareSteps === 0) throw new Error("Aucune commande Cloudflare à rejouer");
