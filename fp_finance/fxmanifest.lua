-- FiveM Project: financing
fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'fp_finance'
author 'FiveM Project'
description 'Shared loan system for houses, LS Customs repairs and upgrades, plus a /loans menu'
version '1.0.0'

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
}

client_scripts {
    'client/main.lua',
    'client/propsale.lua', -- FiveM Project
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua',
    'server/propsale.lua', -- FiveM Project
}

files {
    'fp_finance.sql',
}

dependencies {
    'ox_lib',
    'oxmysql',
    'qbx_core',
}
