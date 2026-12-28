// Rejoue le job build-scan de build-scan-push.yml avec un Grype factice et un cache GitHub en mémoire, run après run.
import { spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { tmpdir } from "node:os";
import { expressions } from "../checks/expressions.mjs";

const workflow = JSON.parse(readFileSync(0, "utf8"));
const job = workflow.jobs["build-scan"];
const grype = resolve("tests/build-scan-push/fake-grype.sh");
const root = mkdtempSync(join(tmpdir(), "bsp-db-cache-"));
process.on("exit", () => rmSync(root, { recursive: true, force: true }));

// Sémantique d'actions/cache v6.1.0 (src/restoreImpl.ts, src/saveImpl.ts, action.yml) : une entrée ne se réécrit pas,
// `cache-hit` reste vide sans correspondance, une erreur du service vaut une absence et un avertissement à l'enregistrement,
// une clé vide fait échouer la restauration, et `actions/cache` n'enregistre en fin de job que si le job réussit.
const store = [];

// Actions sans effet sur la base de vulnérabilités quand rien n'est publié.
const inert = /^(actions\/(checkout|upload-artifact)|docker\/(setup-docker-action|setup-qemu-action|setup-buildx-action|build-push-action))@/;

function run({ latest, updateFails = false, checkFails = false, cacheDown = false, environment = "github-hosted" }) {
  const dir = join(root, "runner");
  rmSync(dir, { recursive: true, force: true });
  const home = join(dir, "home");
  const temp = join(dir, "temp");
  const workspace = join(dir, "workspace");
  for (const path of [home, temp, workspace]) mkdirSync(path, { recursive: true });
  const log = join(dir, "grype.log");
  writeFileSync(log, "");

  const inputs = Object.fromEntries(Object.entries(workflow.on.workflow_call.inputs).map(([key, spec]) =>
    [key, spec.default ?? (spec.type === "boolean" ? false : "")]));
  Object.assign(inputs, { version: "1.0.0", push: false });
  const github = { event_name: "pull_request", ref: "refs/pull/1/merge", repository: "naqa92/app",
    event: { repository: { name: "app" } }, run_id: "1", run_attempt: "1", workspace };
  const runner = { temp, os: "Linux", arch: "X64", environment };
  // Une sortie jamais écrite vaut '' dans une expression GitHub.
  const context = (outputs, outcome) => ({ outcome,
    outputs: new Proxy(outputs, { get: (target, name) => target[name] ?? "" }) });
  const steps = Object.fromEntries(job.steps.filter((step) => step.id).map((step) => [step.id, context({}, "skipped")]));
  const env = {};
  let failed = false;
  const { evaluate, render } = expressions(inputs, steps, github, { failed: () => failed, runner, env });
  const rendered = (values) => Object.fromEntries(Object.entries(values ?? {}).map(([key, value]) => [key, render(value)]));
  Object.assign(env, rendered(workflow.env), rendered(job.env));

  const saves = [];
  const errors = [];
  const post = [];
  const expand = (path) => resolve(workspace, path.replace(/^~(?=\/|$)/, env.HOME ?? home).replace(/(\/\*\*?)+$/, ""));
  const list = (value) => String(value ?? "").split("\n").map((line) => line.trim()).filter(Boolean);
  const validKey = (key) => key.length <= 512 && !key.includes(",");

  function restore(options) {
    const key = options.key ?? "";
    const paths = list(options.path).map(expand);
    if (!key || !paths.length || !validKey(key)) throw new Error(`cache : clé ou chemin refusé (clé '${key}')`);
    const outputs = { "cache-primary-key": key };
    let entry;
    if (!cacheDown) {
      const entries = store.filter((candidate) => candidate.version === paths.join("\n")).reverse();
      entry = entries.find((candidate) => candidate.key === key);
      for (const prefix of [key, ...list(options["restore-keys"])]) {
        entry ??= entries.find((candidate) => candidate.key.startsWith(prefix));
      }
    }
    if (entry) {
      outputs["cache-hit"] = String(entry.key === key);
      outputs["cache-matched-key"] = entry.key;
      if (String(options["lookup-only"]) !== "true") {
        entry.files.forEach((files, index) => files && cpSync(files, paths[index], { recursive: true }));
      }
    } else if (String(options["fail-on-cache-miss"]) === "true") {
      throw new Error("cache : fail-on-cache-miss");
    }
    return outputs;
  }

  function save(key, path) {
    const paths = list(path).map(expand);
    const version = paths.join("\n");
    if (cacheDown || !key || !validKey(key) || !paths.some(existsSync)) return;
    // Sur une clé existante, le service refuse l'écriture : la tentative compte, l'entrée reste celle d'origine.
    const taken = store.some((entry) => entry.key === key && entry.version === version);
    const files = paths.map((source, index) => {
      if (!existsSync(source)) return null;
      const copy = join(mkdtempSync(join(root, "cache-")), String(index));
      cpSync(source, copy, { recursive: true });
      return copy;
    });
    const holds = files.filter(Boolean).flatMap((files) =>
      spawnSync("find", [files, "-name", "vulnerability.db", "-exec", "cat", "{}", ";"], { encoding: "utf8" }).stdout);
    const entry = { key, version, files, holds: holds.join("") };
    if (!taken) store.push(entry);
    saves.push(entry);
  }

  function action(step) {
    const [name] = step.uses.split("@");
    const options = rendered(step.with);
    if (name === "anchore/scan-action/download-grype") return { cmd: grype };
    if (name === "actions/cache/restore") return restore(options);
    if (name === "actions/cache/save") return save(options.key, options.path), {};
    if (name === "actions/cache") {
      const outputs = restore(options);
      if (outputs["cache-hit"] !== "true") post.push(() => save(options.key, options.path));
      return outputs;
    }
    if (inert.test(step.uses)) return {};
    throw new Error(`action non prévue par le rejeu : ${step.uses}`);
  }

  function script(step) {
    const file = join(dir, "step.sh");
    const output = join(dir, "output");
    const environment = join(dir, "env");
    writeFileSync(output, "");
    writeFileSync(environment, "");
    const inherited = { ...env, ...rendered(step.env) };
    writeFileSync(file, render(step.run));
    const flags = step.shell === "bash" ? ["--noprofile", "--norc", "-eo", "pipefail"] : ["-e"];
    const result = spawnSync("bash", [...flags, file], {
      cwd: workspace,
      encoding: "utf8",
      env: { PATH: `${dirname(grype)}:${process.env.PATH}`, HOME: home, RUNNER_TEMP: temp, RUNNER_OS: "Linux",
        RUNNER_ARCH: "X64", GITHUB_OUTPUT: output, GITHUB_ENV: environment, GITHUB_WORKSPACE: workspace,
        ...inherited, FAKE_LOG: log, FAKE_LATEST: latest, FAKE_UPDATE_FAIL: updateFails ? "1" : "",
        FAKE_CHECK_FAIL: checkFails ? "1" : "" },
    });
    Object.assign(env, assignments(environment));
    return { status: result.status, stderr: result.stderr, outputs: assignments(output) };
  }

  // Fichiers de commandes du runner : `nom=valeur` ou `nom<<FIN … FIN`.
  function assignments(file) {
    const values = {};
    const lines = readFileSync(file, "utf8").split("\n");
    for (let index = 0; index < lines.length; index += 1) {
      const block = lines[index].match(/^([^=<]+)<<(.+)$/);
      if (block) {
        const body = [];
        while (++index < lines.length && lines[index] !== block[2]) body.push(lines[index]);
        values[block[1]] = body.join("\n");
      } else if (lines[index].includes("=")) {
        const split = lines[index].indexOf("=");
        values[lines[index].slice(0, split)] = lines[index].slice(split + 1);
      }
    }
    return values;
  }

  for (const step of job.steps) {
    const condition = String(step.if ?? "success()").replace(/^\s*\$\{\{|\}\}\s*$/g, "");
    const gated = /\b(success|failure|always|cancelled)\(/.test(condition) ? condition : `success() && (${condition})`;
    if (!evaluate(gated)) continue;
    let outputs = {};
    let ok = true;
    try {
      if (step.uses) {
        outputs = action(step);
      } else {
        const result = script(step);
        outputs = result.outputs;
        ok = result.status === 0;
        if (!ok) errors.push(`${step.name ?? step.id} : code ${result.status} ${result.stderr.trim()}`);
      }
    } catch (error) {
      ok = false;
      errors.push(error.message);
    }
    if (step.id) steps[step.id] = context(outputs ?? {}, ok ? "success" : "failure");
    if (!ok && !render(step["continue-on-error"] ?? false).includes("true")) failed = true;
  }
  if (!failed) post.forEach((finish) => finish());

  const calls = readFileSync(log, "utf8").split("\n").filter(Boolean);
  const seen = (command) => calls.filter((line) => line.startsWith(`${command} `)).map((line) => line.split("=")[1]);
  return { ok: !failed, errors, updates: seen("update"), scans: seen("scan"), saves };
}

let failures = 0;
function check(scenario, actual, expected) {
  if (JSON.stringify(actual) === JSON.stringify(expected)) return;
  failures += 1;
  console.error(`FAIL: ${scenario} : ${JSON.stringify(actual)}, attendu ${JSON.stringify(expected)}`);
}

// `avant` est la base présente sur le runner quand `db update` démarre, `scan` la base scannée, `enregistre` le contenu mis en cache.
function expect(scenario, options, expected) {
  const result = run(options);
  check(scenario, {
    ok: result.ok,
    avant: result.updates,
    scan: result.scans,
    enregistre: result.saves.map((entry) => entry.holds),
  }, expected);
  if (result.ok !== expected.ok) console.error(result.errors.join("\n"));
  return result;
}

expect("runner auto-hébergé : base téléchargée, jamais envoyée au cache GitHub", { latest: "A", environment: "self-hosted" },
  { ok: true, avant: ["none"], scan: ["A"], enregistre: [] });
const first = expect("cache vide, base A", { latest: "A" },
  { ok: true, avant: ["none"], scan: ["A"], enregistre: ["A"] });
expect("base A inchangée : cache exact, mise à jour relancée, rien à enregistrer", { latest: "A" },
  { ok: true, avant: ["A"], scan: ["A"], enregistre: [] });
const next = run({ latest: "B" });
check("base B publiée le même jour", { ok: next.ok, scan: next.scans, enregistre: next.saves.map((entry) => entry.holds) },
  { ok: true, scan: ["B"], enregistre: ["B"] });
check("deux bases, deux clés", new Set([...first.saves, ...next.saves].map((entry) => entry.key)).size, 2);
expect("base B inchangée", { latest: "B" }, { ok: true, avant: ["B"], scan: ["B"], enregistre: [] });

expect("cache en erreur", { latest: "B", cacheDown: true }, { ok: true, avant: ["none"], scan: ["B"], enregistre: [] });
expect("mise à jour en échec, cache exact", { latest: "B", updateFails: true },
  { ok: false, avant: ["B"], scan: [], enregistre: [] });
const stale = run({ latest: "C", updateFails: true });
check("mise à jour en échec, base neuve", { ok: stale.ok, maj: stale.updates.length, scan: stale.scans, enregistre: stale.saves.length },
  { ok: false, maj: 1, scan: [], enregistre: 0 });

// Sans identité lisible, aucune clé ne doit être commune à deux bases.
store.length = 0;
for (const latest of ["A", "B"]) {
  const result = run({ latest, checkFails: true });
  check(`db check en échec, base ${latest}`, { ok: result.ok, scan: result.scans }, { ok: true, scan: [latest] });
  if (!result.ok) console.error(result.errors.join("\n"));
  check(`db check en échec, base ${latest} : aucune base d'un autre run sous sa clé`,
    result.updates.filter((had) => had !== "none" && had !== latest), []);
}

process.exit(failures ? 1 : 0);
