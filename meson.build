project(
  'hypr-network-manager',
  ['vala', 'c'],
  version: '0.3.0',
  default_options: ['warning_level=2']
)

i18n = import('i18n')

buildtype = get_option('buildtype')
is_release_like = buildtype == 'release' or buildtype == 'debugoptimized'

if is_release_like
  add_project_arguments(
    '-D_FORTIFY_SOURCE=3',
    '-fstack-protector-strong',
    '-Wformat',
    '-Wformat-security',
    language: ['c']
  )
endif

if host_machine.system() == 'linux'
  add_project_link_arguments(
    '-Wl,-z,relro',
    '-Wl,-z,now',
    '-Wl,-z,noexecstack',
    language: ['c']
  )
endif

create_ap_dir = get_option('libexecdir') / 'hypr-network-manager'
install_data(
  'scripts/hypr-create-ap/hypr-create-ap',
  install_dir: create_ap_dir,
  install_mode: 'rwxr-xr-x',
)

project_license_dir = get_option('datadir') / 'licenses' / meson.project_name()
install_data(
  'LICENSE',
  install_dir: project_license_dir,
)
install_data(
  'scripts/hypr-create-ap/LICENSE',
  install_dir: project_license_dir,
  rename: 'LICENSE.create_ap',
)

polkit_base_dir = get_option('polkit-dir') != '' ? get_option('polkit-dir') : get_option('datadir') / 'polkit-1'
polkit_actions_dir = polkit_base_dir / 'actions'
polkit_rules_dir = polkit_base_dir / 'rules.d'

hotspot_helper_installed_path = get_option('prefix') / create_ap_dir / 'hypr-hotspot-helper'
hotspot_helper_dev_path = meson.current_build_dir() / 'vala' / 'hypr-hotspot-helper-dev'

conf_data_polkit = configuration_data()
conf_data_polkit.set('HOTSPOT_HELPER_PATH', hotspot_helper_installed_path)
conf_data_polkit.set('HOTSPOT_HELPER_DEV_PATH', hotspot_helper_dev_path)

if get_option('install-polkit')
  install_data(
    'packaging/polkit/20-hypr-network-manager-create-ap.rules',
    install_dir: polkit_rules_dir,
    install_mode: 'rw-r--r--',
  )
endif

configure_file(
  input: 'packaging/polkit/org.hypr-network-manager.create-ap.policy.in',
  output: 'org.hypr-network-manager.create-ap.policy',
  configuration: conf_data_polkit,
  install: get_option('install-polkit'),
  install_dir: polkit_actions_dir,
)

configure_file(
  input: 'packaging/polkit/org.hypr-network-manager.create-ap.dev.policy.in',
  output: 'org.hypr-network-manager.create-ap.dev.policy',
  configuration: conf_data_polkit,
  install: get_option('install-polkit') and get_option('install-dev-polkit'),
  install_dir: polkit_actions_dir,
)

subdir('vala')
subdir('po')
