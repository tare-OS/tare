project('tare-sources', 'c',
  license: 'MIT',
  meson_version: '>= 1.0',
  default_options: ['c_std=gnu11', 'warning_level=2'])

add_project_arguments('-Werror=implicit-function-declaration', language: 'c')

fs = import('fs')

dependencies = [
  dependency('glib-2.0', version: '>= 2.76'),
  dependency('gio-2.0'),
  dependency('gio-unix-2.0'),
  dependency('json-glib-1.0'),
]

# Every src/ts-*.c, but main.c, so that the tests can use them.
sources = files(
  'src/ts-apt.c',
  'src/ts-check.c',
  'src/ts-commands.c',
  'src/ts-error.c',
  'src/ts-key.c',
  'src/ts-refresh.c',
  'src/ts-run.c',
  'src/ts-source.c',
  'src/ts-system.c',
)

# Every tests/test-*.c, by the name between "test-" and ".c".
tests = [
  'apt',
  'change',
  'check',
  'cli',
  'commands',
  'key',
  'list',
  'refresh',
  'run',
  'source',
]

include = include_directories('src')
library = static_library('ts', sources, dependencies: dependencies)

# What the tests share. It is not a test itself.
test_library = static_library('ts-test', 'tests/ts-test.c', dependencies: dependencies)

program = executable('tare-sources', 'src/main.c',
  dependencies: dependencies,
  link_with: library,
  install: true)

install_man('doc/tare-sources.1')

# Which command asks for which password.
install_data('data/dev.tareos.sources.policy',
  install_dir: get_option('datadir') / 'polkit-1' / 'actions',
  install_mode: 'rw-r--r--')

# The folder that make-definitions.sh made of data/sources, which has the keys too.
definitions = get_option('definitions')

# All that is in it, to go to /usr/share/tare/sources.
definition_files = [
  'claude-desktop.catalog/icons/downloads.claude.ai/128x128/com.anthropic.Claude.png',
  'claude-desktop.catalog/xml/downloads.claude.ai.xml',
  'claude-desktop.sources',
  'docker.pref',
  'docker.sources',
  'github-cli.sources',
  'mozilla.catalog/icons/packages.mozilla.org/128x128/firefox.png',
  'mozilla.catalog/xml/packages.mozilla.org.xml',
  'mozilla.pref',
  'mozilla.sources',
  'nvidia.catalog/icons/tare/128x128/dev.tareos.NvidiaDriver.png',
  'nvidia.catalog/xml/tare-nvidia-driver.xml',
  'nvidia.pref',
  'nvidia.sources',
  'vscode.catalog/icons/packages.microsoft.com/128x128/com.microsoft.VSCode.png',
  'vscode.catalog/xml/packages.microsoft.com.xml',
  'vscode.sources',
]

if not fs.is_absolute(definitions)
  error('run make-definitions.sh DIR first, and then meson setup with -Ddefinitions=DIR, the full path of that folder')
endif

foreach name : definition_files
  path = definitions / name
  if not fs.is_file(path) or (name.endswith('.sources') and not fs.read(path).contains('\nSigned-By:'))
    error(path, 'is missing or has no key: run make-definitions.sh first, which makes that folder')
  endif
  install_data(path,
    install_dir: get_option('datadir') / 'tare' / 'sources' / fs.parent(name),
    install_mode: 'rw-r--r--')
endforeach

foreach name : tests
  test(name,
    executable('test-' + name, 'tests/test-' + name + '.c',
      dependencies: dependencies,
      include_directories: include,
      link_with: [library, test_library]),
    depends: program,
    env: {
      'TS_DEFINITIONS': definitions,
      'TS_POLICY': meson.current_source_dir() / 'data' / 'dev.tareos.sources.policy',
      'TS_PROGRAM': program.full_path(),
      'TS_TESTS': meson.current_source_dir() / 'tests',
    },
    timeout: 120)
endforeach
