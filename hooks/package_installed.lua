local herdr = require("herdr")

-- mise only knows installed and missing, so a mod behind its origin is reported
-- missing; PackageInstall then updates it.
function PLUGIN:PackageInstalled(ctx)
    local mods = herdr.parse_all(ctx.packages)
    local status = herdr.status(mods)
    local results = {}
    for i, mod in ipairs(mods) do
        local s = status[mod.folder]
        -- Prune passes the installed revision, unlike normal "latest" requests.
        local ok = s.state == "current" or (ctx.packages[i].version ~= nil and s.state == "outdated")
        table.insert(results, { name = mod.name, state = ok and "installed" or "missing",
            version = ok and s.revision or nil })
    end
    return { packages = results }
end
