local herdr = require("herdr")

function PLUGIN:PackageUninstall(ctx)
    if ctx.dry_run then return end
    herdr.remove(herdr.parse_all(ctx.packages))
end
