-- FiveM Project: Rank & File perks - small passive bonuses that unlock with track levels
fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'fp_perks'
author 'FiveM Project'
description 'Rank & File: modest level-gated perks (GTA skill stats, sprint and swim speed, carry weight)'
version '1.0.0'

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
}

server_scripts {
    'server/main.lua',
}

client_scripts {
    'client/main.lua',
}

dependencies {
    'ox_lib',
    'qbx_core',
    'ox_inventory',
    'fp_progression',
}
