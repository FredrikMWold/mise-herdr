local herdr = require("herdr")

-- The Herdr app updates itself, so only mods are upgraded.
function PLUGIN:PackageUpgrade(ctx)
    local _, mods = herdr.split(ctx.packages)
    herdr.sync(mods, ctx.dry_run)
end
