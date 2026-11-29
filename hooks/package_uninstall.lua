local herdr = require("herdr")

function PLUGIN:PackageUninstall(ctx)
    local app, mods = herdr.split(ctx.packages)
    if app then
        error("uninstall the Herdr app yourself")
    end
    herdr.remove(mods)
end
