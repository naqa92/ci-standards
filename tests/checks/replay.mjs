import { spawnSync } from "node:child_process";
import { copyFileSync, cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { expressions } from "./expressions.mjs";

const [root, workspace, temp, name, inputJson, selectedJob] = process.argv.slice(2);
const skipRun = process.env.REPLAY_SKIP_RUN ? new RegExp(process.env.REPLAY_SKIP_RUN) : null;
const workflow = readYaml(join(root, ".github/workflows", name + ".yml"));
const call = workflow.on.workflow_call;
const [jobName, job] = selectedJob ? [selectedJob, workflow.jobs[selectedJob]] : Object.entries(workflow.jobs)[0];
const runner = { temp: mkdtempSync(join(temp, "runner-")) };
const github = {
  event_name: "pull_request",
  repository: "naqa92/ci-standards",
  ref: "refs/pull/42/merge",
  workspace,
  base_ref: "",
  ...JSON.parse(process.env.REPLAY_GITHUB ?? "{}"),
};
const files = Object.fromEntries(["ENV", "OUTPUT", "PATH"].map((key) => [
  "GITHUB_" + key, join(runner.temp, key),
]));
const env = {
  ...process.env, ...files, GITHUB_WORKSPACE: workspace, RUNNER_TEMP: runner.temp,
  GITHUB_REPOSITORY: github.repository, GITHUB_EVENT_NAME: github.event_name, GITHUB_REF: github.ref,
};

function readYaml(path) {
  const result = spawnSync("yq", ["-o=json", path], { encoding: "utf8" });
  if (result.status !== 0) throw new Error(result.stderr || `Lecture impossible : ${path}`);
  return JSON.parse(result.stdout);
}

function defaults(definitions, overrides) {
  return { ...Object.fromEntries(Object.entries(definitions ?? {}).map(([key, spec]) =>
    [key, spec.default ?? (spec.type === "boolean" ? false : "")])), ...overrides };
}

function variables(values, render) {
  return Object.fromEntries(Object.entries(values ?? {}).map(([key, value]) => [key, render(value)]));
}

function lines(path) {
  return readFileSync(path, "utf8").split("\n").filter(Boolean);
}

function pairs(path) {
  return Object.fromEntries(lines(path).filter((line) => line.includes("=")).map((line) => {
    const split = line.indexOf("=");
    return [line.slice(0, split), line.slice(split + 1)];
  }));
}

const journal = [];

function downloadGitopsArtifact(options) {
  // actions/download-artifact v8.0.2 (src/download-artifact.ts) extracts a single
  // match directly at path and selects artifacts in the current run without a token.
  const { REPLAY_GITOPS_ARTIFACT: artifact, REPLAY_GITOPS_ARTIFACT_ID: id } = process.env;
  const path = resolve(workspace, options.path ?? ".");
  if (!artifact || options["artifact-ids"] !== id ||
      ["name", "pattern", "github-token", "repository", "run-id"].some((key) => options[key]) ||
      options["skip-decompress"] === "true" || !path.startsWith(runner.temp + "/") ||
      (existsSync(path) && readdirSync(path).length !== 0)) {
    throw new Error("Téléchargement de rejeu : ID, portée ou destination inattendus");
  }
  cpSync(artifact, path, { recursive: true, verbatimSymlinks: true });
  writeFileSync(join(workspace, "downloaded-artifact-id"), id);
  return { outcome: "success", outputs: { "download-path": path } };
}

function replay(sequence, inputs, context, inherited, directory) {
  const steps = {};
  let failed = false;
  const { evaluate, render } = expressions(inputs, steps, context, { failed: () => failed, runner, env, job: { workflow_repository: "naqa92/ci-standards", workflow_sha: "1234567890abcdef1234567890abcdef12345678" } });
  for (const step of sequence) {
    const condition = String(step.if ?? "true").replace(/^\$\{\{\s*|\s*\}\}$/g, "");
    const explicitStatus = /\b(success|failure|cancelled|always)\s*\(/.test(condition);
    let result = { outcome: "skipped", conclusion: "skipped", outputs: {} };
    if ((!failed || explicitStatus) && evaluate(condition)) {
      const stepEnv = { ...inherited, ...variables(step.env, render) };
      const actionRef = step.uses ?? "";
      const previewJob = name === "argocd-diff-preview" && sequence === job.steps;
      const previewUpload = previewJob && jobName === "render" && step.id === "upload"
        && actionRef.startsWith("actions/upload-artifact@");
      if (previewJob && jobName === "comment" && actionRef.startsWith("actions/download-artifact@")) {
        const path = resolve(workspace, render(step.with.path));
        mkdirSync(path, { recursive: true });
        copyFileSync(join(workspace, "diff.md"), join(path, "diff.md"));
        result = { outcome: "success", outputs: {} };
      } else if (name === "gitops-validate" && sequence === job.steps &&
          /^actions\/download-artifact@[0-9a-f]{40}$/.test(actionRef)) {
        result = downloadGitopsArtifact(variables(step.with, render));
      } else if (previewUpload || /^(actions\/checkout|hashicorp\/setup-terraform|astral-sh\/setup-uv)@/.test(actionRef)
          || (skipRun && skipRun.test(step.run ?? ""))) {
        // Les copies temporaires représentent le checkout. Terraform et uv viennent du PATH.
        result = { outcome: "success", outputs: {} };
      } else if (step.uses) {
        if (!step.uses.startsWith("$/.github/actions/") && !step.uses.startsWith("./.github/actions/")) {
          throw new Error(`Action hors rejeu : ${step.uses}`);
        }
        const path = resolve(root, step.uses.slice(2));
        const action = readYaml(join(path, "action.yml"));
        if (action.runs.using !== "composite") throw new Error(`Action hors rejeu : ${step.uses}`);
        const nested = replay(action.runs.steps, variables(defaults(action.inputs, variables(step.with, render)), String),
          { ...context, action_path: path }, stepEnv, ".");
        result = {
          outcome: nested.outcome,
          outputs: variables(Object.fromEntries(Object.entries(action.outputs ?? {}).map(([key, spec]) =>
            [key, spec.value])), nested.render),
        };
      } else {
        for (const file of Object.values(files)) writeFileSync(file, "");
        const started = Date.now();
        const command = spawnSync("bash", ["-eo", "pipefail", "-c", render(step.run)], {
          cwd: resolve(workspace, render(step["working-directory"] ?? directory)),
          env: { ...env, ...stepEnv }, stdio: ["ignore", 2, 2],
        });
        if (command.error) throw command.error;
        if (command.signal) throw new Error(`Étape interrompue : ${command.signal}`);
        result = { outcome: command.status === 0 ? "success" : "failure", outputs: pairs(files.GITHUB_OUTPUT), ms: Date.now() - started };
        Object.assign(env, pairs(files.GITHUB_ENV));
        env.PATH = [...lines(files.GITHUB_PATH).reverse(), env.PATH].join(":");
      }
      const allow = String(step["continue-on-error"] ?? "false");
      result.conclusion = result.outcome === "failure" && evaluate(allow.replace(/^\$\{\{\s*|\s*\}\}$/g, ""))
        ? "success" : result.outcome;
      failed ||= result.conclusion === "failure";
    }
    journal.push({ name: step.name ?? step.id ?? step.uses ?? "", outcome: result.outcome, ms: result.ms ?? 0, run: step.run ?? "" });
    if (step.id) steps[step.id] = result;
  }
  return { outcome: failed ? "failure" : "success", render };
}

const inputs = defaults(call.inputs, JSON.parse(inputJson));
const initial = expressions(inputs, {}, github, { runner, env });
const result = replay(job.steps, inputs, github, variables({ ...workflow.env, ...job.env }, initial.render),
  job.defaults?.run?.["working-directory"] ?? ".");
const outputs = variables(job.outputs, result.render);
const boundary = expressions(inputs, {}, github, { jobs: { [jobName]: { outputs } }, runner, env });
console.log(JSON.stringify({ result: result.outcome, steps: journal, outputs: variables(
  Object.fromEntries(Object.entries(call.outputs ?? {}).map(([key, spec]) => [key, spec.value])), boundary.render,
) }));
