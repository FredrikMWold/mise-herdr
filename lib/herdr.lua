local cmd = require("cmd")

local M = {}

local PRELUDE = [[
set -u
export PATH="$HOME/.local/bin:$PATH" GIT_TERMINAL_PROMPT=0
mods="${HERDR_APP_HOME:-$HOME/.config/herdr-app}/mods"
tab=$(printf '\t')
key() { printf '%s' "$1" | tr 'A-Z' 'a-z' | sed -E 's#^[a-z][a-z0-9+.-]*://##; s#^[^@/]*@##; s#^([^/:]+):#\1/#; s#/+$##; s#\.git$##'; }
]]

-- Each script reads one package per line from $PACKAGES and prints one tab-separated result per line.
local function run(script, packages, extra)
    local lines = {}
    for _, pkg in ipairs(packages) do
        table.insert(lines, pkg.folder .. "\t" .. pkg.url)
    end
    local env = { PACKAGES = table.concat(lines, "\n") }
    for key, value in pairs(extra or {}) do
        env[key] = value
    end
    local results = {}
    for line in cmd.exec(PRELUDE .. script, { env = env }):gmatch("[^\n]+") do
        local fields = {}
        for field in (line .. "\t"):gmatch("([^\t]*)\t") do
            table.insert(fields, field)
        end
        results[fields[1]] = fields
    end
    return results
end

-- "app" is the Herdr app; anything else is a mod: owner/repo on GitHub or a git URL,
-- optionally followed by #folder. The folder defaults to the repository name without "herdr-".
function M.parse(name)
    if name == "app" then
        return { name = name, app = true }
    end
    local source, folder = name:match("^(.-)#([%w._-]+)$")
    source = source or name
    local url = source
    if source:match("^[%w._-]+/[%w._-]+$") then
        url = "https://github.com/" .. source .. ".git"
    end
    if not folder then
        folder = url:gsub("/+$", ""):gsub("%.git$", ""):match("([^/:]+)$"):gsub("^herdr%-", "")
    end
    if folder == "" or folder:match("^%.") then
        error("cannot derive a mod folder from " .. name .. "; add #folder")
    end
    return { name = name, url = url, folder = folder }
end

function M.split(packages)
    local app, mods = nil, {}
    for _, pkg in ipairs(packages) do
        local parsed = M.parse(pkg.name)
        if parsed.app then
            app = parsed
        else
            table.insert(mods, parsed)
        end
    end
    return app, mods
end

function M.app_version()
    return cmd.exec([[
export PATH="$HOME/.local/bin:$PATH"
command -v herdr-app >/dev/null 2>&1 && command -v hc >/dev/null 2>&1 || exit 0
herdr-app --version 2>/dev/null | head -n1 | grep -oE '[0-9][0-9A-Za-z.+-]*' | head -n1 || echo installed
]]):gsub("%s+$", "")
end

-- Maps each mod folder to { state, revision, reason }. States: missing, current,
-- outdated (origin has commits the checkout lacks) and foreign (not a checkout of the
-- declared origin). Remote heads are cached for $MISE_HERDR_REMOTE_TTL minutes (default 15,
-- 0 disables the cache); unreachable origins count as current.
function M.status(mods)
    local results = run([[
cache="${XDG_CACHE_HOME:-$HOME/.cache}/mise-herdr"
mkdir -p "$cache"
ttl="${MISE_HERDR_REMOTE_TTL:-15}"
printf '%s\n' "$PACKAGES" | {
  while IFS="$tab" read -r folder url; do
    [ -n "$folder" ] || continue
    (
      dir="$mods/$folder"
      if [ ! -e "$dir" ]; then printf '%s\tmissing\t\t\n' "$folder"; exit 0; fi
      origin=$(git -C "$dir" config --get remote.origin.url 2>/dev/null) || origin=
      if [ ! -d "$dir/.git" ] || [ "$(key "$origin")" != "$(key "$url")" ]; then
        printf '%s\tforeign\t\t%s is not a checkout of %s\n' "$folder" "$dir" "$url"; exit 0
      fi
      rev=$(git -C "$dir" rev-parse --short HEAD 2>/dev/null)
      file="$cache/$(printf '%s' "$url" | sha256sum | cut -c1-32)"
      if [ "$ttl" = 0 ] || [ -z "$(find "$file" -mmin "-$ttl" 2>/dev/null)" ]; then
        sha=$(timeout 10 git ls-remote "$url" HEAD 2>/dev/null | cut -f1)
        [ -z "$sha" ] || { printf '%s\n' "$sha" >"$file.$$" && mv "$file.$$" "$file"; }
      fi
      state=current
      if [ -s "$file" ]; then
        read -r sha <"$file"
        git -C "$dir" merge-base --is-ancestor "$sha" HEAD 2>/dev/null || state=outdated
      fi
      printf '%s\t%s\t%s\t\n' "$folder" "$state" "$rev"
    ) &
  done
  wait
}
]], mods)
    local status = {}
    for _, mod in ipairs(mods) do
        local fields = results[mod.folder] or {}
        status[mod.folder] = { state = fields[2] or "missing", revision = fields[3], reason = fields[4] }
    end
    return status
end

-- Clones missing mods and brings outdated ones to origin's default branch. A mod with
-- local changes, unpushed commits or another branch checked out is left alone with a
-- warning, as is one whose new code fails `herdr-app check` (it is rolled back).
-- A clean checkout whose commits origin rewrote is reset, since nothing local is lost.
function M.sync(mods, dry_run)
    if #mods == 0 then
        return
    end
    local results = run([[
check() {
  command -v herdr-app >/dev/null 2>&1 || return 0
  out=$(herdr-app check "$1" 2>&1) || { printf '%s' "$out" | tr '\t\n' '  '; return 1; }
}
printf '%s\n' "$PACKAGES" | while IFS="$tab" read -r folder url; do
  [ -n "$folder" ] || continue
  dir="$mods/$folder"
  report() { printf '%s\t%s\t%s\n' "$folder" "$1" "$2"; }
  if [ ! -e "$dir" ]; then
    if [ -n "$DRY_RUN" ]; then report ok "would clone $url"; continue; fi
    mkdir -p "$mods"
    if ! git clone --quiet "$url" "$dir" 2>/dev/null; then report skip "could not clone $url"; continue; fi
    if ! err=$(check "$dir"); then rm -rf -- "$dir"; report skip "$url fails herdr-app check: $err"; continue; fi
    report ok "cloned $url"
    continue
  fi
  origin=$(git -C "$dir" config --get remote.origin.url 2>/dev/null) || origin=
  if [ ! -d "$dir/.git" ] || [ "$(key "$origin")" != "$(key "$url")" ]; then
    report skip "is not a checkout of $url"; continue
  fi
  if [ -n "$(git -C "$dir" status --porcelain 2>/dev/null)" ]; then
    report skip "has local changes; commit and push them first"; continue
  fi
  published=$(git -C "$dir" for-each-ref --contains HEAD --count=1 --format=x refs/remotes/origin)
  branch=$(git -C "$dir" ls-remote --symref origin HEAD 2>/dev/null | sed -n 's#^ref: refs/heads/\(.*\)\tHEAD$#\1#p')
  if [ -z "$branch" ]; then report skip "could not reach origin"; continue; fi
  current=$(git -C "$dir" symbolic-ref --quiet --short HEAD) || current=
  if [ -n "$current" ] && [ "$current" != "$branch" ]; then
    report skip "is on branch $current, not $branch"; continue
  fi
  if [ -n "$DRY_RUN" ]; then report ok "would update"; continue; fi
  old=$(git -C "$dir" rev-parse HEAD)
  if ! git -C "$dir" fetch --quiet --no-tags --prune origin; then report skip "could not fetch origin"; continue; fi
  target="refs/remotes/origin/$branch"
  if git -C "$dir" merge-base --is-ancestor HEAD "$target"; then
    how="updated"
  elif [ -n "$published" ]; then
    how="reset to rewritten origin/$branch"
  else
    report skip "has commits that are not on origin/$branch; push or reconcile them first"; continue
  fi
  if [ -n "$current" ]; then
    git -C "$dir" reset --quiet --hard "$target"
  else
    git -C "$dir" checkout --quiet -B "$branch" "$target"
    git -C "$dir" branch --quiet --set-upstream-to="origin/$branch" "$branch"
  fi
  if ! err=$(check "$dir"); then
    git -C "$dir" reset --quiet --hard "$old"
    report skip "new code fails herdr-app check, kept $(git -C "$dir" rev-parse --short HEAD): $err"; continue
  fi
  report ok "$how to $(git -C "$dir" rev-parse --short HEAD)"
done
]], mods, { DRY_RUN = dry_run and "1" or "" })
    for _, mod in ipairs(mods) do
        local fields = results[mod.folder] or { mod.folder, "skip", "produced no result" }
        if fields[2] == "ok" then
            print(mod.folder .. ": " .. fields[3])
        else
            print("WARNING " .. mod.folder .. " " .. fields[3])
        end
    end
end

function M.install_app(dry_run)
    if M.app_version() ~= "" then
        return
    end
    if dry_run then
        print("would install the Herdr app from releases.herdr.dev")
        return
    end
    cmd.exec([[
set -eu
export PATH="$HOME/.local/bin:$PATH"
installer=$(mktemp)
trap 'rm -f -- "$installer"' EXIT
curl --fail --silent --show-error --location https://releases.herdr.dev/app/install.sh --output "$installer"
HERDR_RELEASES_URL=https://releases.herdr.dev sh "$installer" >&2
]])
    if M.app_version() == "" then
        error("the Herdr installer did not provide herdr-app and hc")
    end
    print("installed the Herdr app")
end

-- Removes mod checkouts that hold nothing unpublished.
function M.remove(mods)
    local results = run([[
printf '%s\n' "$PACKAGES" | while IFS="$tab" read -r folder url; do
  [ -n "$folder" ] || continue
  dir="$mods/$folder"
  if [ ! -e "$dir" ]; then printf '%s\tok\n' "$folder"; continue; fi
  if [ -n "$(git -C "$dir" status --porcelain 2>/dev/null)" ] ||
     [ -z "$(git -C "$dir" for-each-ref --contains HEAD --count=1 --format=x refs/remotes/origin)" ]; then
    printf '%s\tkept\n' "$folder"; continue
  fi
  rm -rf -- "$dir" && printf '%s\tok\n' "$folder"
done
]], mods)
    for _, mod in ipairs(mods) do
        if (results[mod.folder] or {})[2] ~= "ok" then
            error(mod.folder .. " has unpublished work; remove it yourself")
        end
    end
end

return M
