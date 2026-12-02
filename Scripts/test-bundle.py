#!/usr/bin/env python3
"""Exercise the generated SwiftPM lookup without a build-directory fallback."""
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
bin_dir = Path(subprocess.check_output(
    ['swift', 'build', '-c', 'release', '--show-bin-path'], cwd=root, text=True).strip())
# Native SwiftPM layout first; the swift-build backend keeps it under Intermediates.
accessor_path = bin_dir / 'KeyboardShortcuts.build/DerivedSources/resource_bundle_accessor.swift'
if not accessor_path.exists():
    accessor_path = next((root / '.build').glob(
        'out/Intermediates.noindex/*/Release/KeyboardShortcuts*.build/DerivedSources/resource_bundle_accessor.swift'))
accessor = accessor_path.read_text()
with tempfile.TemporaryDirectory(prefix='holdimg-bundle-') as directory:
    task_dir = Path(directory)
    app = task_dir / 'ResourceProbe.app'
    (app / 'Contents/MacOS').mkdir(parents=True)
    info = plistlib.loads((root / 'Resources/Info.plist').read_bytes())
    info['CFBundleExecutable'] = 'ResourceProbe'
    (app / 'Contents/Info.plist').write_bytes(plistlib.dumps(info))
    (app / 'Contents/Resources').mkdir()
    for bundle in (root / 'build/HoldImg.app/Contents/Resources').glob('*.bundle'):
        shutil.copytree(bundle, app / 'Contents/Resources' / bundle.name)
    # Simulate a recipient without the developer's build directory.
    accessor = re.sub(r'let buildPath = "[^"]+"',
                      'let buildPath = "/nonexistent-holdimg-build-resources"', accessor)
    (task_dir / 'Accessor.swift').write_text(accessor)
    (task_dir / 'main.swift').write_text('import AppKit\nimport KeyboardShortcuts\n_ = NSApplication.shared\nlet recorder = KeyboardShortcuts.RecorderCocoa(for: KeyboardShortcuts.Name("HoldImg.ResourceProbe"))\nprecondition(recorder.placeholderString != "record_shortcut", "shortcut localization was not packaged")\nprint("PASS: distributed Recorder loads resources without build fallback")\n')
    executable = app / 'Contents/MacOS/ResourceProbe'
    library = task_dir / 'libKeyboardShortcuts.dylib'
    sources = list((root / 'Vendor/KeyboardShortcuts/Sources/KeyboardShortcuts').glob('*.swift'))
    subprocess.run(['swiftc', '-emit-library', '-emit-module', '-module-name', 'KeyboardShortcuts',
                    '-swift-version', '5', *map(str, sources), str(task_dir / 'Accessor.swift'),
                    '-emit-module-path', str(task_dir / 'KeyboardShortcuts.swiftmodule'),
                    '-o', str(library)], check=True)
    subprocess.run(['swiftc', '-I', str(task_dir), '-L', str(task_dir), '-lKeyboardShortcuts',
                    '-Xlinker', '-rpath', '-Xlinker', str(task_dir),
                    str(task_dir / 'main.swift'), '-o', str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
