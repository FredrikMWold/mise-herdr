local herdr = require("herdr")

function PLUGIN:PackageUninstall(ctx)
    herdr.remove(herdr.parse_all(ctx.packages))
end
