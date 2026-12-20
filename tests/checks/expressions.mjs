import { runInNewContext } from "node:vm";

export function expressions(inputs, steps, github, {
  failed = () => false, cancelled = () => false, jobs = {}, job = {}, runner, env,
} = {}) {
  function evaluate(expression) {
    const source = expression.replace(/\b(inputs|steps|jobs|outputs|env)\.([\w-]+)/g, (_, object, key) =>
      `${object}[${JSON.stringify(key)}]`);
    return runInNewContext(source, {
      inputs, steps, jobs, job, github, runner, env, success: () => !failed(),
      failure: failed, cancelled, always: () => true,
    }, { timeout: 100 });
  }
  function render(value) {
    return String(value ?? "").replace(/\$\{\{\s*(.*?)\s*\}\}/g,
      (_, expression) => String(evaluate(expression) ?? ""));
  }
  return { evaluate, render };
}
