local herdr = require("herdr")

function PLUGIN:PackageInstall(ctx)
    local app, mods = herdr.split(ctx.packages)
    if app then
        herdr.install_app(ctx.dry_run)
    end
    herdr.sync(mods, ctx.dry_run)
end
