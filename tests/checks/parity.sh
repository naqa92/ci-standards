#!/usr/bin/env bash
# Vérifie le contrat GitHub du job groupé et la consommation de ses sorties par le self-test.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../static/lib.sh"

target=${1:-all}
workflow=.github/workflows/checks.yml
selftest=.github/workflows/self-test-checks.yml
[ -f "$workflow" ] || { err "checks : $workflow absent"; exit "$fail"; }
[ -f "$selftest" ] || { err "checks : $selftest absent"; exit "$fail"; }

[ "$(yq "$is_call" "$workflow")" = true ] || err "checks : aucun déclencheur workflow_call"
yq -e '(.jobs | length == 1) and ([.jobs[] | select(has("runs-on") and (.strategy.matrix == null))] | length == 1)' "$workflow" >/dev/null ||
  err "checks : un seul job de runner sans matrice est attendu"

checkout='.jobs[].steps[] | select((.uses // "") | test("^actions/checkout@"))'
[ "$(yq "[$checkout] | length" "$workflow")" = 1 ] || err "checks : un seul checkout est attendu"
[ "$(yq "$checkout | .with.fetch-depth" "$workflow")" = 0 ] || err "checks : le checkout doit lire tout l'historique"
for name in secrets-scan lint-python lint-node version conformance; do
  for caller in "$workflow" ".github/workflows/$name.yml"; do
    ref="\$/.github/actions/$name"
    [ "$(workflow_action "$caller" "$name")" = "$ref" ] || err "$caller : un appel unique à $ref est attendu"
  done
  action=".github/actions/$name/action.yml"
  [ -f "$action" ] && [ "$(yq '.runs.using' "$action")" = composite ] || err "$action : action composite attendue"
  if [ -f "$action" ]; then
    yq -e '[.runs.steps[] | select((.uses // "") | test("^actions/checkout@"))] | length == 0' "$action" >/dev/null ||
      err "$action : le checkout doit rester dans le workflow appelant"
  fi
done

calls=$(yq '.jobs | to_entries[] | select(.value.uses == "$/.github/workflows/checks.yml") | .key' "$selftest")
[ -n "$calls" ] || { err "checks : aucun appel groupé dans le self-test"; exit "$fail"; }

jobs=$(yq -o=json '.jobs' "$selftest")
for output in secrets-findings lint-findings conformance-findings version; do
  for call in $calls; do
    if jq -e --arg call "$call" --arg output "$output" '
      any(.[]; ."continue-on-error" != true and
        ((.needs | if type == "string" then [.] else . // [] end) | index($call)) and
        ([.. | strings] | any(contains("needs." + $call + ".outputs." + $output))))
    ' <<<"$jobs" >/dev/null; then
      continue 2
    fi
  done
  err "checks : aucun job de vérification ne consomme la sortie $output"
done

if [[ "$target" = all || "$target" = findings || "$target" = self-test ]]; then
  jq -e --argjson calls "$(jq -Rn '[inputs]' <<<"$calls")" '
    any(.[]; . as $verify |
      (."continue-on-error" != true) and
      any((.needs | if type == "string" then [.] else . // [] end)[]; . as $call |
        ($calls | index($call)) and
        any(($verify.env // {}) | to_entries[];
          (.value | contains("needs." + $call + ".outputs.conformance-findings")) and
          (.key as $var | any($verify.steps[]? | .run // "";
            contains("test \"$" + $var + "\" = false")))
        )
      )
    )
  ' <<<"$jobs" >/dev/null ||
    err "self-test checks : aucun appel ne vérifie conformance-findings=false"
fi

if [[ "$target" = all || "$target" = findings || "$target" = order ]]; then
  yq -o=json '.jobs[].steps' "$workflow" | jq -e '
    def indexes($names): [to_entries[] | .value.uses as $ref |
      select($names | any("$/.github/actions/" + . == $ref)) | .key];
    (indexes(["conformance", "version"]) | max) < (indexes(["lint-node", "lint-python"]) | min)
  ' >/dev/null || err "ordre : la version et les juges doivent lire le checkout avant le lint"
fi

jactionlint --profile correctness "$workflow" "$selftest" || err "checks : workflow ou self-test invalide"
case "$target" in self-test|order) exit "$fail" ;; esac

root=$PWD
replay_root=$root
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
install -m 0600 /dev/null "$work/log"
fixture=tests/fixtures/conformance/conforme
lint=tests/fixtures/lint
npm=tests/fixtures/lint-node/npm

replay() {
  node "$root/tests/checks/replay.mjs" "$replay_root" "$app" "$work" "$@" 2>"$work/log"
}

case "$target" in
  all) scenarios=(python node secret python-format node-format conformance unversioned node-install python-install audit-ignore tag-prefix check-release) ;;
  findings) scenarios=(node-install python-install audit-ignore tag-prefix check-release) ;;
  node-install|python-install|audit-ignore|tag-prefix|check-release) scenarios=("$target") ;;
  *) err "scénario checks inconnu : $target"; exit "$fail" ;;
esac
for scenario in "${scenarios[@]}"; do
  replay_root=$root
  app="$work/$scenario"
  mkdir -p "$app/.github"
  cp -R "$fixture/github/workflows" "$app/.github/"
  cp "$fixture/renovate.json" "$app/"
  ci="$app/.github/workflows/ci.yml"
  yq -i '
    .jobs.checks = .jobs.conformance |
    .jobs.checks.uses |= sub("conformance[.]yml", "checks.yml") |
    .jobs.checks.uses line_comment = "v1.0.0" |
    del(.jobs.secrets-scan, .jobs.lint-python, .jobs.version, .jobs.conformance,
        .jobs.build-scan-push, .jobs.release, .jobs.update-gitops)
  ' "$ci"

  language=python
  manifest=pyproject.toml
  expected_version=0.1.1
  expected_secret=false expected_lint=false expected_conformance=false
  case "$scenario" in
    node|node-format|node-install|tag-prefix)
      language=node manifest=package.json expected_version=1.4.10
      cp "$npm"/{.npmrc,package.json,package-lock.json,app.js} "$app/"
      jq '.version = "1.4.7"' "$npm/package.json" >"$app/package.json"
      printf '.github/\nrenovate.json\n' >"$app/.prettierignore"
      ;;
    audit-ignore) cp tests/fixtures/audit/nofix/{pyproject.toml,uv.lock,app.py} "$app/" ;;
    unversioned) language="" manifest="" expected_version="" ;;
    *) cp "$lint/clean"/{pyproject.toml,uv.lock,app.py} "$app/" ;;
  esac
  case "$scenario" in
    secret) expected_secret=true ;;
    python-format) cp "$lint/badformat/app.py" "$app/"; expected_lint=true ;;
    node-format) cp tests/fixtures/lint-node/npm-badformat/app.js "$app/"; expected_lint=true ;;
    node-install)
      jq '.devDependencies.prettier = "0.0.0"' "$app/package.json" >"$work/package.json"
      mv "$work/package.json" "$app/package.json"
      cp tests/fixtures/conformance/renovate-deviant/renovate.json "$app/"
      ;;
    python-install)
      printf 'lockfile illisible\n' >"$app/uv.lock"
      cp tests/fixtures/conformance/renovate-deviant/renovate.json "$app/"
      ;;
    conformance)
      cp tests/fixtures/conformance/renovate-deviant/renovate.json "$app/"
      expected_conformance=true
      ;;
  esac
  LANGUAGE="$language" MANIFEST="$manifest" yq -i '
    .jobs.checks.with.language = strenv(LANGUAGE) |
    .jobs.checks.with.manifest = strenv(MANIFEST)
  ' "$ci"
  git -C "$app" init -q
  git -C "$app" config user.name fixture
  git -C "$app" config user.email fixture@example.invalid
  git -C "$app" remote add origin https://github.com/naqa92/ci-standards.git
  if [ "$scenario" = secret ]; then
    bash tests/fixtures/secrets/build-leak-branch.sh "$app"
    git -C "$app" checkout -q fixtures/secrets-leak
  fi
  if [ "$scenario" = check-release ]; then
    replay_root="$work/archive"
    mkdir "$replay_root"
    cp -R "$root/.github" "$root/default.json" "$replay_root/"
    git archive HEAD .github/actions/conformance/release.txt | tar -xf - -C "$replay_root"
    RELEASE_SHA=$(git rev-parse HEAD) yq -i '
      .jobs.checks.uses |= sub("@[0-9a-f]{40}$", "@" + strenv(RELEASE_SHA)) |
      .jobs.checks.uses line_comment = "v999.999.999"
    ' "$ci"
  fi
  git -C "$app" add .
  git -C "$app" commit -qm fixture
  git -C "$app" tag v0.1.0
  git -C "$app" tag v1.4.9

  inputs=$(jq -cn --arg language "$language" --arg manifest "$manifest" '
    {language: $language, manifest: $manifest, "fail-on-findings": false, "check-release": false}')
  case "$scenario" in
    node-install|python-install)
      standalone=$(replay "lint-$language" '{"fail-on-findings":false}')
      version=$(replay version "$(jq -cn --arg path "$manifest" '{manifest: $path}')")
      conform=$(replay conformance '{"check-release":false,"fail-on-findings":false}')
      grouped=$(replay checks "$inputs")
      jq -en --argjson lint "$standalone" --argjson version "$version" --argjson conform "$conform" \
        --argjson grouped "$grouped" --arg expected "$expected_version" '
        $lint.result == "failure" and $version.result == "success" and $conform.result == "success"
        and $version.outputs.version == $expected and $conform.outputs.findings == "true"
        and $grouped.result == "failure" and $grouped.outputs.version == $expected
        and $grouped.outputs."conformance-findings" == "true"
      ' >/dev/null || err "$scenario : checks doit échouer à l’installation et conserver version $expected_version et conformance-findings=true ($grouped ; autonomes $standalone $version $conform)"
      continue
      ;;
    audit-ignore)
      for advisory in '' PYSEC-2026-1325; do
        standalone=$(replay lint-python "$(jq -cn --arg id "$advisory" '{"audit-ignore": $id}')")
        grouped=$(replay checks "$(jq --arg id "$advisory" 'del(."fail-on-findings") | ."audit-ignore" = $id' <<<"$inputs")")
        result=failure finding=true
        if [ -n "$advisory" ]; then result=success finding=false; fi
        jq -en --argjson lint "$standalone" --argjson grouped "$grouped" --arg result "$result" --arg finding "$finding" '
          $lint.result == $result and $lint.outputs.findings == $finding
          and $grouped.result == $result and $grouped.outputs."lint-findings" == $finding
        ' >/dev/null || err "audit-ignore : ID '$advisory' attendu $result, findings=$finding ($grouped ; autonome $standalone)"
      done
      continue
      ;;
    tag-prefix)
      git -C "$app" tag app-v1.4.20
      for prefix in v app-v; do
        expected=1.4.10
        if [ "$prefix" = app-v ]; then expected=1.4.21; fi
        version=$(replay version "$(jq -cn --arg prefix "$prefix" '{manifest:"package.json","tag-prefix":$prefix}')")
        grouped=$(replay checks "$(jq --arg prefix "$prefix" '."tag-prefix" = $prefix' <<<"$inputs")")
        jq -en --argjson version "$version" --argjson grouped "$grouped" --arg expected "$expected" '
          $version.result == "success" and $version.outputs.version == $expected
          and $grouped.result == "success" and $grouped.outputs.version == $expected
        ' >/dev/null || err "tag-prefix : $prefix doit donner $expected ($grouped ; autonome $version)"
      done
      continue
      ;;
    check-release)
      for option in off default on; do
        settings=$(jq -cn --arg option "$option" '
          if $option == "off" then {"check-release":false}
          elif $option == "on" then {"check-release":true} else {} end')
        conform=$(replay conformance "$settings")
        grouped=$(replay checks "$(jq -c --argjson settings "$settings" 'del(."check-release", ."fail-on-findings") + $settings' <<<"$inputs")")
        result=failure finding=true
        if [ "$option" = off ]; then result=success finding=false; fi
        jq -en --argjson conform "$conform" --argjson grouped "$grouped" --arg result "$result" --arg finding "$finding" '
          $conform.result == $result and $conform.outputs.findings == $finding
          and $grouped.result == $result and $grouped.outputs."conformance-findings" == $finding
        ' >/dev/null || {
          cat "$work/log" >&2
          err "check-release : $option doit donner $result, findings=$finding pour un tag absent ($grouped ; autonome $conform)"
        }
      done
      continue
      ;;
  esac
  grouped=$(replay checks "$inputs") || { cat "$work/log" >&2; err "$scenario : rejeu checks impossible"; continue; }
  secret=$(replay secrets-scan '{"fail-on-findings":false}') ||
    { cat "$work/log" >&2; err "$scenario : rejeu secrets-scan impossible"; continue; }
  conform=$(replay conformance '{"check-release":false,"fail-on-findings":false}') ||
    { cat "$work/log" >&2; err "$scenario : rejeu conformance impossible"; continue; }
  lint_result='{"result":"success","outputs":{"findings":""}}'
  standalone_version='{"result":"success","outputs":{"version":""}}'
  if [ -n "$language" ]; then
    lint_result=$(replay "lint-$language" '{"fail-on-findings":false}') ||
      { cat "$work/log" >&2; err "$scenario : rejeu lint-$language impossible"; continue; }
  fi
  if [ -n "$manifest" ]; then
    standalone_version=$(replay version "$(jq -cn --arg path "$manifest" '{manifest: $path}')") ||
      { cat "$work/log" >&2; err "$scenario : rejeu version impossible"; continue; }
  fi
  jq -en --argjson grouped "$grouped" --argjson secret "$secret" --argjson lint "$lint_result" \
    --argjson conform "$conform" --argjson version "$standalone_version" \
    --arg es "$expected_secret" --arg el "$expected_lint" --arg ec "$expected_conformance" --arg ev "$expected_version" \
    --arg language "$language" '
    [$grouped, $secret, $lint, $conform, $version] | all(.result == "success")
    and ($grouped.outputs."secrets-findings" == $es and $secret.outputs.findings == $es)
    and (if $language == "" then ($grouped.outputs."lint-findings" | . == "" or . == "false")
         else ($grouped.outputs."lint-findings" == $el and $lint.outputs.findings == $el) end)
    and ($grouped.outputs."conformance-findings" == $ec and $conform.outputs.findings == $ec)
    and ($grouped.outputs.version == $ev and $version.outputs.version == $ev)
  ' >/dev/null || err "$scenario : verdicts ou sorties inattendus (checks $grouped, secrets $secret, lint $lint_result, conformance $conform, version $standalone_version)"

  if [[ "$scenario" = secret || "$scenario" = python-format || "$scenario" = node-format || "$scenario" = conformance ]]; then
    blocking=$(replay checks "$(jq 'del(."fail-on-findings")' <<<"$inputs")") ||
      { cat "$work/log" >&2; err "$scenario : rejeu du verdict bloquant impossible"; continue; }
    jq -e '.result == "failure"' <<<"$blocking" >/dev/null ||
      err "$scenario : le finding doit faire échouer checks par défaut ($blocking)"
  fi
done
exit "$fail"
