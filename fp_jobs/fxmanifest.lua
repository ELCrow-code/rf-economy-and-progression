-- FiveM Project: fp_jobs (2026-11-11) - small custom job pieces for the Qbox server:
--   hotdog stand job, judge/lawyer law desk (duty, boss menu, lawyer pass, inmates, bail),
--   car dealer desk at the luxury showroom (duty, boss menu), and a wine buyer for the vineyard job.
fx_version 'cerulean'
game 'gta5'
lua54 'yes'
use_experimental_fxv2_oal 'yes'

name 'fp_jobs'
author 'FiveM Project'
version '1.0.0'

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
}

client_scripts {
    '@qbx_core/modules/playerdata.lua',
    'client/utils.lua',
    'client/hotdog.lua',
    'client/doj.lua',
    'client/dealer.lua',
    'client/wine.lua',
}

server_scripts {
    'server/hotdog.lua',
    'server/doj.lua',
    'server/wine.lua',
}

dependencies {
    'ox_lib',
    'ox_target',
    'ox_inventory',
    'qbx_core',
}
