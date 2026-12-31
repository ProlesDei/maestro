#!/usr/bin/env bash
set -euo pipefail

repo_url=${MAESTRO_REPO:-https://github.com/ProlesDei/maestro.git}
ref=main
ref_given=false
mode=install
home=
home_given=false
external=false
binding=skills/maestro-working-principles/scripts/workflow
harnesses=".claude/skills .agents/skills"
manifest=.maestro/manifest
tab=$(printf '\t')

die() { echo "maestro: $*" >&2; exit 1; }
trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP

while [ $# -gt 0 ]; do
  case $1 in
    --ref) [ $# -ge 2 ] || die "--ref needs a tag, branch or full commit sha"; ref=$2; ref_given=true; shift 2 ;;
    --uninstall) mode=uninstall; shift ;;
    --external) external=true; shift ;;
    --home) home_given=true; if [ $# -ge 2 ] && [ "${2#-}" = "$2" ]; then home=$2; shift; fi; shift ;;
    -h|--help) echo "usage: install.sh [--ref <tag|branch|full sha>] [--home [dir] [--external]] [--uninstall]"; exit 0 ;;
    *) die "unknown option: $1 (see --help)" ;;
  esac
done

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
is_source=false
if [ -d "$here/skills" ] && [ "$(git -C "$here" rev-parse --show-toplevel 2>/dev/null)" = "$here" ]; then
  is_source=true
fi

if [ "$home_given" = false ] && [ "$(head -n 1 "$here/manifest" 2>/dev/null)" = "home 1" ]; then
  home_given=true home=$here
fi
if [ "$external" = true ] && [ "$home_given" = false ]; then die "--external needs --home outside the project"; fi
if [ "$home_given" = true ]; then
  home=${home:-$HOME/.maestro}
  case $home in /*) ;; *) home=$PWD/$home ;; esac
  if [ -d "$home" ]; then home=$(cd "$home" && pwd -P)
  elif [ -d "$(dirname "$home")" ]; then home=$(cd "$(dirname "$home")" && pwd -P)/$(basename "$home"); fi
  if [ -f "$home/$binding" ] && [ "$(cat "$home/$binding")" != default ]; then external=true; fi
fi

if [ "$mode" = install ] && { [ "$is_source" = false ] || [ "$ref_given" = true ]; }; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  git init -q "$tmp"
  git -C "$tmp" fetch -q --depth 1 "$repo_url" "$ref" || die "couldn't fetch $ref from $repo_url"
  git -C "$tmp" -c advice.detachedHead=false checkout -q FETCH_HEAD
  [ -f "$tmp/install.sh" ] && [ -d "$tmp/skills" ] || die "$ref has no install.sh and skills/; pick a newer one"
  if [ "$home_given" = true ]; then
    grep -q -- '--home' "$tmp/install.sh" || die "$ref has no --home install; pick a newer one"
    if [ "$external" = true ]; then
      bash "$tmp/install.sh" --home "$home" --external
    else
      bash "$tmp/install.sh" --home "$home"
    fi
  else
    bash "$tmp/install.sh"
  fi
  exit
fi

if [ "$home_given" = true ]; then
  # A user-level install: skills in $home, linked from ~/.claude/skills and
  # ~/.agents/skills, outside any repo, so nothing to stage or commit.
  hm=$home/manifest
  phys() { if [ -d "$1" ]; then (cd "$1" && pwd -P); else echo "$1"; fi; }
  links='' seen=''
  if [ "$external" = true ] && [ "$mode" = install ]; then
    parent=$(dirname "$home")
    [ -d "$parent" ] && [ ! -L "$home" ] || die "choose an external home with an existing parent"
    if git -C "$parent" rev-parse --git-dir >/dev/null 2>&1 || git -C "$home" rev-parse --git-dir >/dev/null 2>&1; then
      die "choose a home outside any repo"
    fi
    project=$(bash "$here/${binding}.sh" identity) || exit
    if [ -f "$hm" ] && [ "$(cat "$home/$binding")" != "$project" ]; then
      echo "maestro: refused: choose a separate home for this project" >&2
      exit 8
    fi
  fi
  for h in "$HOME/.claude/skills" "$HOME/.agents/skills"; do
    [ "$external" = false ] || break
    p=$(phys "$h")
    case " $seen " in *" $p "*) continue ;; esac
    seen="$seen $p" links="$links $h"
  done
  if [ -f "$hm" ]; then
    [ "$(head -n 1 "$hm")" = "home 1" ] || die "$hm isn't one a Maestro home install wrote; pick another folder"
    changed=$(cd "$home" && {
      awk -F'\t' '$1=="f"{print $2 "\t" $3}' manifest | while IFS="$tab" read -r sum p; do
        if [ ! -f "$p" ] || [ -L "$p" ] || [ "$(git hash-object --stdin < "$p")" != "$sum" ]; then echo "$home/$p"; fi
      done
      awk -F'\t' '$1=="d"{print $2}' manifest | while IFS= read -r d; do
        if [ -d "$d" ]; then find "$d" ! -type d; fi
      done | while IFS= read -r p; do grep -qxF "f$tab$(git hash-object --stdin < "$p" 2>/dev/null)$tab$p" manifest || echo "$home/$p"; done
      awk -F'\t' '$1=="l"{print $2 "\t" $3}' manifest | while IFS="$tab" read -r target p; do
        if { [ -e "$p" ] || [ -L "$p" ]; } && [ "$(readlink "$p")" != "$target" ]; then echo "$p"; fi
      done
    } | LC_ALL=C sort -u | head -20) || true
    [ -z "$changed" ] || die "these paths differ from what Maestro placed; move your changes aside, then run this again:"$'\n'"$(echo "$changed" | sed 's/^/  /')"
  elif [ "$mode" = uninstall ]; then
    die "no Maestro home install in $home"
  elif [ -e "$home" ] && { [ ! -d "$home" ] || [ -n "$(ls -A "$home")" ]; }; then
    die "$home exists and Maestro didn't place it; pick a new or empty folder"
  fi
  ours() { [ -f "$hm" ] && P=$1 awk -F'\t' '$1=="l" && $3==ENVIRON["P"] {f=1} END {exit !f}' "$hm"; }
  names=
  if [ "$mode" = install ]; then
    for d in "$here"/skills/maestro-*/; do
      if [ -f "$d/SKILL.md" ]; then names="$names $(basename "$d")"; fi
    done
    [ -n "$names" ] || die "no maestro-* skills found in $here/skills"
    clash=$(for n in $names; do for h in $links; do
      if { [ -e "$h/$n" ] || [ -L "$h/$n" ]; } && ! ours "$h/$n"; then echo "  $h/$n"; fi
    done; done)
    [ -z "$clash" ] || die "these paths exist and Maestro didn't place them; rename or remove them first:"$'\n'"$clash"
    for h in $links; do
      if [ -e "$h" ] && [ ! -d "$h" ]; then die "$h exists and isn't a folder"; fi
    done
    mkdir -p "$home"
    stage=$(mktemp -d "$home/.stage.XXXXXX")
    trap 'rm -rf "$stage"' EXIT
    mkdir "$stage/skills"
    echo "home 1" > "$stage/manifest"
    for n in $names; do
      cp -R "$here/skills/$n" "$stage/skills/$n"
      if [ "$external" = true ]; then
        awk '{print} /^---$/ && ++n == 2 {print "\n**External workflow.** Read [the project rules for external work](../maestro-working-principles/SKILL.md#external-workflow) first. Skip the default workflow. Never merge, even manually."}' \
          "$here/skills/$n/SKILL.md" > "$stage/skills/$n/SKILL.md"
      fi
      printf 'd\tskills/%s\n' "$n" >> "$stage/manifest"
    done
    if [ "$external" = true ]; then echo "$project" > "$stage/$binding"; fi
    cp "$here/install.sh" "$stage/install.sh" && chmod +x "$stage/install.sh"
    version=$(git -C "$here" rev-parse HEAD)
    echo "$version" > "$stage/VERSION"
    (cd "$stage" && find skills install.sh VERSION -type f | LC_ALL=C sort | while IFS= read -r p; do
      printf 'f\t%s\t%s\n' "$(git hash-object --stdin < "$p")" "$p"
    done) >> "$stage/manifest"
    for n in $names; do for h in $links; do
      printf 'l\t%s\t%s\n' "$home/skills/$n" "$h/$n" >> "$stage/manifest"
    done; done
  fi
  trap '' INT TERM HUP
  if [ -f "$hm" ]; then
    awk -F'\t' '$1=="l"{print $3}' "$hm" | while IFS= read -r p; do if [ -L "$p" ]; then rm -f -- "$p"; fi; done
    awk -F'\t' '$1=="d"{print $2}' "$hm" | while IFS= read -r d; do rm -rf -- "${home:?}/$d"; done
    rm -f -- "$home/install.sh" "$home/VERSION" "$hm"
  fi
  if [ "$mode" = uninstall ]; then
    rmdir "$home/skills" 2>/dev/null || true
    rmdir "$home" 2>/dev/null || true
    echo "maestro: removed the home install in $home"
    exit 0
  fi
  mkdir -p "$home/skills"
  for n in $names; do mv -- "$stage/skills/$n" "$home/skills/$n"; done
  mv -- "$stage/install.sh" "$stage/VERSION" "$home/"
  for n in $names; do for h in $links; do mkdir -p "$h" && ln -s "$home/skills/$n" "$h/$n"; done; done
  mv -- "$stage/manifest" "$hm"
  set -- $names
  if [ "$external" = true ]; then
    echo "maestro: installed $# external skills at $version in $home; no global links, nothing to commit"
  else
    echo "maestro: installed $# skills at $version in $home, linked from$links; nothing to commit"
  fi
  exit 0
fi

root=$(git rev-parse --show-toplevel 2>/dev/null) || die "run this from inside your project's git repo"
root=$(cd "$root" && pwd -P)
cd "$root"
[ "$(git config --type=bool core.symlinks 2>/dev/null || echo true)" = true ] ||
  die "core.symlinks is false, so git checks out the skill links as text files; run git config core.symlinks true, then git checkout -- any links already written as text, and run this again (on Windows, clone in WSL)"
linked=
for link in .claude/skills .agents/skills; do
  for real in .agents/skills .claude/skills; do
    if [ "$link" != "$real" ] && [ -L "$link" ] && [ -d "$real" ] && [ ! -L "$real" ] &&
      [ "$(cd "$link" && pwd -P)" = "$(cd "$real" && pwd -P)" ]; then harnesses=$real linked=$link; fi
  done
done
[ "$is_source" = true ] && [ "$here" = "$root" ] && die "run this from your project's repo, not from the Maestro clone"
if [ "$(git config --type=bool core.sparseCheckout 2>/dev/null)" = true ]; then
  want=$(for p in .maestro .maestro/skills $harnesses; do echo "$p/maestro-x"; done)
  [ "$(printf '%s\n' "$want" | git sparse-checkout check-rules 2>/dev/null || echo "$want")" = "$want" ] ||
    die "this sparse checkout leaves out .maestro/, .claude/ or .agents/; run git sparse-checkout add .maestro .claude .agents and run this again"
fi

index=$(git rev-parse --git-path index)
stage=$(mktemp -d "$(git rev-parse --path-format=absolute --git-path maestro-stage.XXXXXX)")
prev=$stage/prev-manifest
index_lock=
created=
finished=false

cleanup() {
  local p failed=false
  trap '' INT TERM HUP
  if [ "$finished" = false ] && [ -f "$stage/incoming" ]; then
    while IFS= read -r p; do
      if [ -e "$stage/old/$p" ] || [ -L "$stage/old/$p" ]; then
        { rm -rf -- "$p" && mv -- "$stage/old/$p" "$p"; } || failed=true
      elif [ ! -e "$stage/new/$p" ] && [ ! -L "$stage/new/$p" ] && grep -qxF -- "$p" "$stage/incoming"; then
        rm -rf -- "$p" || failed=true
      fi
    done < "$stage/all"
    for p in $created; do rmdir "$p" || failed=true; done
  fi
  if [ -n "$index_lock" ]; then rm -f "$index_lock"; fi
  if [ "$failed" = true ]; then
    echo "maestro: rollback failed; backups are in $stage" >&2
  else
    rm -rf "$stage"
  fi
}
trap cleanup EXIT

if ! (set -C; : > "$index.lock") 2>/dev/null; then
  die "git is busy (index.lock exists); try again when it's done"
fi
index_lock=$index.lock

units() {
  awk -F'\t' '$1=="d"{d[$2]=1; print $2; next}
    $1=="f"||$1=="l"{s=$3; while (sub("/[^/]*$", "", s)) if (s in d) next; print $3}' "$1" | LC_ALL=C sort -u
}

parents() {
  local p
  while IFS= read -r p; do
    while [ "${p%/*}" != "$p" ]; do p=${p%/*}; echo "$p"; done
  done | LC_ALL=C sort -u
}

state() {
  local p
  while IFS= read -r p; do
    if [ -L "$p" ]; then printf 'l\t%s\t%s\n' "$(readlink "$p")" "$p"
    elif [ -f "$p" ]; then printf 'f\t%s\t%s\n' "$(git hash-object --stdin < "$p")" "$p"
    elif [ -e "$p" ]; then printf '?\t-\t%s\n' "$p"
    fi
  done
}

snapshot() {
  {
    awk -F'\t' '$1=="f"||$1=="l"{print $3}' "$prev"
    awk -F'\t' '$1=="d"{print $2}' "$prev" | while IFS= read -r d; do
      if [ -d "$d" ]; then find "$d" ! -type d; fi
    done
  } | LC_ALL=C sort -u | state | LC_ALL=C sort
}

present_only() {
  local kind sum p
  while IFS="$tab" read -r kind sum p; do
    if [ -e "$p" ] || [ -L "$p" ]; then printf '%s\t%s\t%s\n' "$kind" "$sum" "$p"; fi
  done
}

check_untouched() {
  local want=cat skip='' changed next rmcmd h
  if [ "$mode" = uninstall ]; then want=present_only; skip=--diff-filter=d; fi
  if ! diff <(grep "^[fl]$tab" "$prev" | $want | LC_ALL=C sort) <(snapshot) > "$stage/diff"; then
    echo "maestro: these paths differ from what Maestro placed:" >&2
    grep '^[<>]' "$stage/diff" | cut -f3 | LC_ALL=C sort -u | head -20 | sed 's/^/  /' >&2
    if [ "$mode" = uninstall ]; then next="and commit"; else next="and then the install one-liner in INSTALL.md"; fi
    rmcmd="git rm -rfq --ignore-unmatch .maestro/skills/maestro-* .maestro/install.sh $manifest .maestro/VERSION .maestro/.gitattributes"
    for h in $harnesses; do rmcmd="$rmcmd $h/maestro-*"; done
    [ -z "$linked" ] || rmcmd="$rmcmd; mkdir -p $harnesses"
    die "undo those changes, then run this again. If you committed them (a formatter or pre-commit hook rewrote files, say), first exclude .maestro/, .claude/skills/maestro-* and .agents/skills/maestro-* from it, then run $rmcmd $next"
  fi
  { echo "$manifest"; cat "$stage/old-units"; } | tr '\n' '\0' > "$stage/specs"
  changed=$({
    xargs -0 git diff --name-only ${skip:+"$skip"} -- < "$stage/specs"
    if [ "$mode" = install ]; then xargs -0 git diff --cached --name-only --diff-filter=D -- < "$stage/specs"; fi
  })
  if [ -n "$changed" ]; then
    echo "maestro: git's index holds changes to these paths that the files don't have:" >&2
    printf '%s\n' "$changed" | LC_ALL=C sort -u | head -20 | sed 's/^/  /' >&2
    die "run git add -f on them so the index matches the files, then run this again"
  fi
}

stage_paths() {
  local p
  while IFS= read -r p; do
    if [ -e "$p" ] || [ -L "$p" ]; then
      git add -A -f -- "$p"
      find "$p" -type f -perm -u+x -exec git update-index --chmod=+x -- {} +
    else git rm -r -q --cached --ignore-unmatch -- "$p"; fi
  done
}

swap_path() {
  local p=$1
  if [ -e "$p" ] || [ -L "$p" ]; then mv -- "$p" "$stage/old/$p"; fi
  if [ -e "$stage/new/$p" ] || [ -L "$stage/new/$p" ]; then mv -- "$stage/new/$p" "$p"; fi
}

if [ -f "$manifest" ]; then
  case $(head -n 1 "$manifest") in
    "format 1") cp "$manifest" "$prev" ;;
    format*) die "$manifest isn't format 1, so a newer Maestro placed it; run the install one-liner in INSTALL.md, which runs the newest installer" ;;
    *)
      if awk -F'\t' 'NF && $1 !~ /^[dfl]$/ {bad = 1; exit} END {exit !bad}' "$manifest"; then die "$manifest isn't one Maestro wrote; move it aside first"; fi
      awk -F'\t' -v OFS='\t' '$1=="d"{$2=".maestro/skills/" $2} {print}' "$manifest" > "$prev" ;;
  esac
  bad=$(awk -F'\t' '$1=="d"{p=$2} $1=="f"||$1=="l"{p=$3} $1!~/^[dfl]$/{next}
    (p ~ /(^|\/)\.\.(\/|$)/ || p !~ /^(\.maestro\/|\.(claude|agents)\/skills\/maestro-)./) && n++ < 20 {print "  " p}' "$prev")
  [ -z "$bad" ] || die "$manifest names paths outside .maestro/, .claude/skills/maestro-* and .agents/skills/maestro-*; Maestro won't touch them:"$'\n'"$bad"
  units "$prev" | { if [ -n "$linked" ]; then grep -v "^$linked/" || true; else cat; fi; } > "$stage/old-units"
elif [ "$mode" = uninstall ]; then
  die "no $manifest here; nothing Maestro placed to remove"
else
  [ ! -e "$manifest" ] && [ ! -L "$manifest" ] || die "$manifest exists and Maestro didn't place it; rename or remove it first"
  : > "$stage/old-units"
fi

echo "format 1" > "$stage/plan"
if [ "$mode" = install ]; then
  for d in .maestro/skills $harnesses; do mkdir -p "$stage/new/$d"; done
  for d in "$here"/skills/maestro-*/; do
    n=$(basename "$d")
    [ -f "$d/SKILL.md" ] || continue
    cp -R "$here/skills/$n" "$stage/new/.maestro/skills/$n"
    for h in $harnesses; do
      ln -s "../../.maestro/skills/$n" "$stage/new/$h/$n"
      [ -L "$stage/new/$h/$n" ] || die "this shell can't make symlinks (on Windows, use WSL)"
    done
    printf 'd\t.maestro/skills/%s\n' "$n" >> "$stage/plan"
  done
  count=$(grep -c "^d$tab" "$stage/plan") || die "no maestro-* skills found in $here/skills"
  cp "$here/install.sh" "$stage/new/.maestro/install.sh"
  chmod +x "$stage/new/.maestro/install.sh"
  version=$(git -C "$here" rev-parse HEAD)
  printf '%s\n' "$version" > "$stage/new/.maestro/VERSION"
  printf '%s -text -eol\n' 'skills/**' /install.sh /manifest /VERSION /.gitattributes > "$stage/new/.maestro/.gitattributes"
  (cd "$stage/new" && find . ! -type d | sed 's|^\./||' | LC_ALL=C sort | state) >> "$stage/plan"
  cp "$stage/plan" "$stage/new/$manifest"
fi
units "$stage/plan" > "$stage/new-units"
{ cat "$stage/old-units" "$stage/new-units"; echo "$manifest"; } | LC_ALL=C sort -u > "$stage/all"
parents < "$stage/all" > "$stage/dirs"

while IFS= read -r d; do
  if [ -L "$d" ]; then die "$d is a symlink; Maestro only installs into real folders"; fi
  if [ -e "$d" ] && [ ! -d "$d" ]; then die "$d exists and isn't a folder"; fi
done < "$stage/dirs"

if [ -f "$manifest" ]; then check_untouched; fi

clash=$(LC_ALL=C comm -13 "$stage/old-units" "$stage/new-units" | while IFS= read -r p; do
  if [ -e "$p" ] || [ -L "$p" ]; then echo "  $p"; fi
done)
[ -z "$clash" ] || die "these paths exist and Maestro didn't place them; rename or remove them first:"$'\n'"$clash"

if [ -f "$index" ]; then cp -p "$index" "$stage/index"; fi
while IFS= read -r p; do
  if [ -e "$stage/new/$p" ] || [ -L "$stage/new/$p" ]; then echo "$p"; fi
done < "$stage/all" > "$stage/incoming"
while IFS= read -r d; do
  mkdir -p "$stage/old/$d"
  if [ ! -d "$d" ]; then mkdir "$d"; created="$d $created"; fi
done < "$stage/dirs"
while IFS= read -r p; do swap_path "$p"; done < "$stage/all"

GIT_INDEX_FILE="$stage/index" stage_paths < "$stage/all"
cp -p "$stage/index" "$index_lock"
trap '' INT TERM HUP
mv -- "$index_lock" "$index"
finished=true
index_lock=
while IFS= read -r p; do
  if [ -n "$linked" ] && [ "${p%/*}" = "$harnesses" ]; then continue; fi
  if [ ! -e "$p" ] && [ ! -L "$p" ]; then rmdir -p "${p%/*}" 2>/dev/null || true; fi
done < "$stage/all"

if [ "$mode" = uninstall ]; then
  echo "maestro: removed and staged; commit to finish"
else
  echo "maestro: installed $count skills at $version and staged them"
  echo "maestro: commit .maestro/, .claude/skills/ and .agents/skills/ to your base branch"
  echo "maestro: if it differs, also commit the Base branch: line to your default branch"
  if git check-ignore -q -- .maestro/project.conf; then
    echo "maestro: warning: Git ignores .maestro/project.conf. Use git add -f .maestro/project.conf to include it." >&2
  fi
fi
