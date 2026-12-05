-- FiveM Project: Rank & File progression - XP, levels and the /progress menu
fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'fp_progression'
author 'FiveM Project'
description 'Rank & File: one progression system (Wheelman, Outdoors, Hustler, Lawman) built on sd-levels'
version '1.0.0'

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/core.lua',
    'server/rewards.lua',
    'server/profile.lua',
}

client_scripts {
    'client/menu.lua',
}

files {
    'sql/fp_progression.sql',
}

dependencies {
    'ox_lib',
    'oxmysql',
    'qbx_core',
    'sd-levels',
}
