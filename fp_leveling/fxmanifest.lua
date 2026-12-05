-- FiveM Project: job and gang XP / automatic ranking
fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'fp_leveling'
author 'FiveM Project'
description 'Players earn XP for police, EMS and gang work, and are promoted automatically'
version '1.0.0'

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua',
}

files {
    'fp_leveling.sql',
}

dependencies {
    'ox_lib',
    'oxmysql',
    'qbx_core',
}
