-- FiveM Project 2026-12-04: car value ledger (money put into each car), Police Fleet desk, vehicle forfeiture
fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'fp_carvalue'
author 'FiveM Project'
description 'Tracks what players paid for each car and its upgrades (dealer buyback value), sells personal police cars, and handles police vehicle forfeiture'
version '1.0.0'

shared_scripts {
    '@ox_lib/init.lua',
    '@qbx_core/modules/lib.lua',
    'config.lua',
}

client_scripts {
    'client/main.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/ledger.lua',
    'server/fleet.lua',
    'server/forfeit.lua',
}

-- FiveM Project 2026-12-04: qbx_vehicles is server-only, so listing it here made clients fail to join with "Couldn't start resource fp_carvalue". The server scripts still call it.
dependencies {
    'ox_lib',
    'oxmysql',
    'qbx_core',
    'qbx_garages',
}
