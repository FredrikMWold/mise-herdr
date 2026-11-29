local herdr = require("herdr")

function PLUGIN:PackageUpgrade(ctx)
    herdr.sync(herdr.parse_all(ctx.packages), ctx.dry_run)
end
