local herdr = require("herdr")

-- mise only knows installed and missing, so a mod behind its origin is reported
-- missing; PackageInstall then updates it.
function PLUGIN:PackageInstalled(ctx)
    local app, mods = herdr.split(ctx.packages)
    local status = herdr.status(mods)
    local results = {}
    if app then
        local version = herdr.app_version()
        table.insert(results, { name = app.name, state = version ~= "" and "installed" or "missing",
            version = version ~= "" and version or nil })
    end
    for _, mod in ipairs(mods) do
        local s = status[mod.folder]
        local ok = s.state == "current"
        table.insert(results, { name = mod.name, state = ok and "installed" or "missing",
            version = ok and s.revision or nil })
    end
    return { packages = results }
end
