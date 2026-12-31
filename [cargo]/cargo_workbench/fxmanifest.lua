fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'cargo_workbench'
description 'Placeable collectible cargo workbench with persistent timed processing'
version '1.0.0'

shared_script '@ox_lib/init.lua'
shared_script 'config.lua'
server_scripts { 'rewards.lua', 'server.lua' }
client_script 'client.lua'

dependencies { 'ox_lib', 'ox_inventory', 'ox_target', 'qbx_core' }
