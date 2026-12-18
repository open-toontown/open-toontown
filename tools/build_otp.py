import os
import subprocess
import sys
from pathlib import Path

source_dir = Path(sys.argv[1])

output_dir = Path('../otpgo/bin/')
output_dir.mkdir(exist_ok=True)

print('OtpGo source directory:', source_dir.resolve())
print('OtpGo build output directory:', output_dir.resolve())

env = os.environ.copy()

# 'GOOS': ('GOARCH',)
BUILD_OS = {
    'windows': ('amd64',),
    'darwin': ('arm64', 'amd64'),
    'linux': ('amd64',)
}

# Build only with the YAML database backend
BUILD_TAGS = ('no_mongodb', 'no_mysql', 'no_postgres', 'no_websocket')

for build_os, archs in BUILD_OS.items():
    for arch in archs:
        env['GOOS'] = build_os
        env['GOARCH'] = arch

        out_exe = f"otpgo_{build_os}_{arch}{'.exe' if build_os == 'windows' else ''}"
        print(f'Building {out_exe}')
        subprocess.run(
            ['go', 'build', '-C', str(source_dir.resolve()),
             '-ldflags=-s -w -buildid=', # strips debug info
             '-o', str(output_dir.resolve()) + os.sep + out_exe,
             '-tags', ','.join(BUILD_TAGS)],
            env=env,
            check=True
        )
