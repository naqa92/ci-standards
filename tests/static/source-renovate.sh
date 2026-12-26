#!/usr/bin/env bash
# La configuration de maintenance suit les outils installés par les workflows.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/source-renovate.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[ -f renovate.json ] || { err "renovate.json absent"; exit "$fail"; }

check() { jq -e --slurpfile p default.json "$2" renovate.json >/dev/null || err "$1"; }

check "extends porte un preset non public (local>, github>, owner/repo)" \
  'all(.extends[]; test(">|/") | not)'
check "extends n'est pas celui du preset plus :disableDependencyDashboard" \
  '.extends == $p[0].extends + [":disableDependencyDashboard"]'
check "créneau, fuseau ou délais différents de ceux du preset" \
  '[.timezone, .schedule, .updateNotScheduled] == [$p[0].timezone, $p[0].schedule, $p[0].updateNotScheduled]
   and ([.packageRules[] | select(.minimumReleaseAge != null)] == [$p[0].packageRules[] | select(.minimumReleaseAge != null and (has("groupName") | not))])'
check "les customManagers ne suivent pas exactement JACTIONLINT_VERSION, GITLEAKS_VERSION, UV_VERSION et TERRAFORM_VERSION" \
  '[.customManagers[] | .depNameTemplate] == ["jdx/jactionlint", "gitleaks/gitleaks", "astral-sh/uv", "hashicorp/terraform"]
   and all(.customManagers[]; .matchStrings[0] | test("^(JACTIONLINT|GITLEAKS|UV|TERRAFORM)_VERSION:"))'
check "la règle outils-ci ne groupe pas les quatre outils avec une note de PR non vide" \
  '[.packageRules[] | select(.groupName == "outils-ci")
    | select(.matchDepNames == ["jdx/jactionlint", "gitleaks/gitleaks", "astral-sh/uv", "hashicorp/terraform"] and (.prBodyNotes | length) >= 1 and all(.prBodyNotes[]; length > 0))] | length == 1'
check "osvVulnerabilityAlerts n'est pas activé : les alertes OSV sur les dépendances transitives (uv.lock de terraform-check) ne produisent pas de PR" \
  '.osvVulnerabilityAlerts == true'
check "seuls les paquets vulnérables des tests NuGetAudit doivent rester figés" \
  '[.packageRules[] | select(.enabled == false) | del(.description)] == [{
     "matchManagers": ["nuget"],
     "matchFileNames": ["tests/fixtures/lint-dotnet/vuln/Fixture.csproj"],
     "matchPackageNames": ["Newtonsoft.Json"],
     "matchCurrentValue": "12.0.1",
     "enabled": false
   }, {
     "matchManagers": ["nuget"],
     "matchFileNames": ["tests/fixtures/lint-dotnet/below-high/Fixture.csproj"],
     "matchPackageNames": ["NuGet.Packaging", "System.IdentityModel.Tokens.Jwt"],
     "enabled": false
   }]'
check "le preset partagé suit encore un outil propre aux workflows de ci-standards" \
  '[$p[0].customManagers[] | .depNameTemplate] == ["go-task/task", "naqa92/ci-standards"] and ([$p[0].packageRules[] | select(.groupName == "outils-ci")] | length == 0)'

exit "$fail"
