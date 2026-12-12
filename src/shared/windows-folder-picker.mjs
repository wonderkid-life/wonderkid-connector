import { execFile } from 'node:child_process';
import path from 'node:path';
import { promisify } from 'node:util';

const run = promisify(execFile);

export async function pickWindowsFolder({ description, initialDirectory = null, allowNewFolder = false,
  platform = process.platform, execute = run } = {}) {
  if (platform !== 'win32') {
    throw Object.assign(new Error('Folder selection is available on Windows.'), { code: 'FOLDER_PICKER_UNAVAILABLE', status: 501 });
  }
  const script = [
    "$ErrorActionPreference = 'Stop'",
    '$OutputEncoding = [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)',
    'Add-Type -AssemblyName System.Windows.Forms',
    '[System.Windows.Forms.Application]::EnableVisualStyles()',
    '$owner = New-Object System.Windows.Forms.Form',
    '$dialog = New-Object System.Windows.Forms.FolderBrowserDialog',
    'try {',
    '  $owner.ShowInTaskbar = $false',
    '  $owner.Opacity = 0',
    '  $owner.TopMost = $true',
    '  $owner.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen',
    '  $dialog.Description = $env:WONDERKID_PICKER_DESCRIPTION',
    "  $dialog.ShowNewFolderButton = $env:WONDERKID_PICKER_NEW_FOLDER -eq '1'",
    '  if ([IO.Directory]::Exists($env:WONDERKID_PICKER_INITIAL)) { $dialog.SelectedPath = $env:WONDERKID_PICKER_INITIAL }',
    '  $owner.Show()',
    '  $owner.Activate()',
    '  $directory = $null',
    '  if ($dialog.ShowDialog($owner) -eq [System.Windows.Forms.DialogResult]::OK) { $directory = $dialog.SelectedPath }',
    '  @{ directory = $directory } | ConvertTo-Json -Compress',
    '} finally {',
    '  $dialog.Dispose()',
    '  $owner.Dispose()',
    '}',
  ].join('\n');
  try {
    const { stdout } = await execute('powershell.exe', ['-NoProfile', '-NonInteractive', '-STA', '-WindowStyle', 'Hidden',
      '-EncodedCommand', Buffer.from(script, 'utf16le').toString('base64')], {
      windowsHide: true, timeout: 10 * 60_000, maxBuffer: 16 * 1024,
      env: { ...process.env, WONDERKID_PICKER_INITIAL: initialDirectory ?? '',
        WONDERKID_PICKER_DESCRIPTION: description, WONDERKID_PICKER_NEW_FOLDER: allowNewFolder ? '1' : '0' },
    });
    const { directory } = JSON.parse(stdout.replace(/^\uFEFF/, '').trim());
    if (directory === null || typeof directory === 'string' && path.isAbsolute(directory)) return directory;
    throw new Error('Invalid selected folder.');
  } catch (cause) {
    throw Object.assign(new Error('Could not complete folder selection. Try choosing the folder again.', { cause }),
      { code: 'FOLDER_PICKER_FAILED' });
  }
}
