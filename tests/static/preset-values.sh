#!/usr/bin/env bash
# Valeurs du preset Renovate lues sur `default.json` sans lancer Renovate : presets étendus, calendrier, types de mise à jour des délais, règle ci-standards.
# À exécuter depuis la racine du repo : devbox run -- bash tests/static/preset-values.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[ -f default.json ] || { err "default.json absent"; exit "$fail"; }

# check <message> <expression jq vraie> : évaluée sur default.json.
check() { jq -e "$2" default.json >/dev/null || err "$1"; }

check "extends n'est pas exactement config:recommended, :semanticCommits, group:allNonMajor, helpers:pinGitHubActionDigestsToSemver" \
  '.extends == ["config:recommended", ":semanticCommits", "group:allNonMajor", "helpers:pinGitHubActionDigestsToSemver"]'
check "schedule, fuseau ou updateNotScheduled différents de '* 0-5 * * 1', Europe/Paris, false" \
  '.schedule == ["* 0-5 * * 1"] and .timezone == "Europe/Paris" and .updateNotScheduled == false'
check "les délais ne portent pas exactement patch+digest à 3 jours puis minor+major à 7 jours" \
  '[.packageRules[] | select(.minimumReleaseAge != null) | [.matchUpdateTypes, .minimumReleaseAge]] == [[["patch", "digest"], "3 days"], [["minor", "major"], "7 days"]]'
check "une majeure ouverte est rebasée ou mise à jour seule : sa CI repartirait chaque semaine" \
  '[.packageRules[] | select(has("rebaseWhen")) | del(.description)] == [{"matchUpdateTypes": ["major"], "rebaseWhen": "never"}]'
check "la règle ci-standards n'est pas exactement : la source publique, groupe ci-standards, le premier lundi du mois, sans délai, sans automerge, avec une note sur devbox.lock" \
  '[.packageRules[] | select(.groupName == "ci-standards") | select(any(.prBodyNotes[]?; contains("devbox.lock"))) | del(.description, .prBodyNotes)]
   == [{"matchPackageNames": ["naqa92/ci-standards"], "groupName": "ci-standards", "schedule": ["* 0-5 1-7 * 1"],
        "minimumReleaseAge": null, "automerge": false}]'

# Les customManagers regex suivent chacun une version figée dont le checksum ne suit pas : la dépendance de go-task/setup-task est ciblée par son nom.
check "le customManager regex de go-task/task est absent" \
  '[.customManagers[] | select(.customType == "regex" and .depNameTemplate == "go-task/task")] | length == 1'
check "le flake nix/terraform appelé par un devbox.json au tag de release n'est pas suivi" \
  '[.customManagers[] | select(.customType == "regex" and .packageNameTemplate == "naqa92/ci-standards" and .datasourceTemplate == "github-releases")
    | select(any(.managerFilePatterns[]; ltrimstr("/") | rtrimstr("/") | . as $p | ("devbox.json", "infra/devbox.json") | test($p)))
    | .matchStrings[] as $m | "    \"github:naqa92/ci-standards/v2.1.0?dir=nix/terraform\"," | capture($m) | .currentValue] | unique == ["v2.1.0"]'
check "aucune règle prBodyNotes ne vise exactement go-task/task avec une note non vide" \
  '[.packageRules[] | select(.matchDepNames == ["go-task/task"] and has("prBodyNotes") and (.prBodyNotes | length) >= 1 and all(.prBodyNotes[]; length > 0))] | length == 1'
check "les règles prBodyNotes ne visent pas exactement les dépendances des customManagers regex, chacune avec une note non vide" \
  '[.customManagers[] | select(.customType == "regex") | .depNameTemplate] as $dep
   | [.packageRules[] | select(has("prBodyNotes"))] as $r
   | ($r | all(.[]; (.prBodyNotes | length) >= 1 and all(.prBodyNotes[]; length > 0)))
   and (($r | map(.matchDepNames // .matchPackageNames) | add | sort) == ($dep | sort))'
check "une dépendance suivie par un customManager regex n'a pas de règle avec son propre groupName (hors allNonMajor et ci-standards) : sa montée entrerait dans la PR groupée avec l'ancien checksum" \
  '[.customManagers[] | select(.customType == "regex") | .depNameTemplate | select(. != "naqa92/ci-standards")] as $dep
   | [.packageRules[] | select(has("prBodyNotes"))] as $r
   | all($dep[]; . as $d | any($r[]; (.matchDepNames | index($d)) != null and ((.groupName // "") | length) > 0 and .groupName != "ci-standards" and .groupName != "allNonMajor"))'

exit "$fail"
