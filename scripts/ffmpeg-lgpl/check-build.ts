// Checks a built FFmpeg for licence problems: configure flags (allow-list), the licence
// banner, and the encoder list. Used on every LGPL build (tools/ffmpeg-lgpl) and on the
// binaries Studio ships.
//
//   tsx scripts/ffmpeg-lgpl/check-build.ts --dir <folder with ffmpeg + ffprobe> --target <id>
//       [--linkage | --linkage-only] [--skip-glibc]
//
// --linkage also checks shared-library dependencies (objdump on Linux, the MinGW objdump for
// Windows builds, otool/lipo on macOS). --linkage-only does that without running the binaries
// (the Windows build is checked on Linux, then run on a Windows runner).
// Exits 1 and prints every violation if anything is wrong.
import { execFile } from 'node:child_process';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

export const TARGETS = ['win32-x64', 'darwin-arm64', 'darwin-x64', 'linux-x64'] as const;
export type TargetId = (typeof TARGETS)[number];

/** Every --enable-* flag any target may use (tools/ffmpeg-lgpl/lib/ffmpeg-flags.sh). A new
 * flag must be added here on purpose, after checking its licence. */
export const ALLOWED_ENABLES: ReadonlySet<string> = new Set([
  '--enable-static',
  '--enable-zlib',
  '--enable-iconv',
  '--enable-libfreetype',
  '--enable-libharfbuzz',
  '--enable-libfribidi',
  '--enable-libass',
  '--enable-libfontconfig',
  '--enable-libopenh264',
  '--enable-pthreads',
  '--enable-w32threads',
  '--enable-mediafoundation',
  '--enable-videotoolbox',
  '--enable-audiotoolbox',
  '--enable-cross-compile',
  // Device switches take a value; only these exact ones are allowed.
  '--enable-indev=lavfi',
]);

const REQUIRED_ENCODERS: Record<TargetId, string[]> = {
  'win32-x64': ['aac', 'h264_mf'],
  'darwin-arm64': ['aac', 'h264_videotoolbox'],
  'darwin-x64': ['aac', 'h264_videotoolbox'],
  'linux-x64': ['aac', 'libopenh264'],
};

// GPL or nonfree encoders. Also caught by the flag allow-list; this is the second line.
const FORBIDDEN_ENCODER = /^(libx26[45].*|libfdk_aac|libxvid|libxavs2?|libvvenc)$/;

export function checkBuildconf(buildconf: string): string[] {
  const at = buildconf.indexOf('configuration:');
  if (at < 0) return ['no configuration found in -buildconf output'];
  const flags = buildconf
    .slice(at + 'configuration:'.length)
    .split(/\s+/)
    .filter((f) => f.startsWith('--enable-'))
    // --enable-indev=<name> keeps its value (the device name matters); other flags drop it.
    .map((f) => (f.startsWith('--enable-indev=') ? f : (f.split('=')[0] ?? f)));
  const out: string[] = [];
  for (const f of new Set(flags)) {
    if (!ALLOWED_ENABLES.has(f)) out.push(`not on the allow-list: ${f}`);
  }
  return out;
}

export function checkLicense(licenseOutput: string): string[] {
  const text = licenseOutput.replace(/\s+/g, ' ');
  const out: string[] = [];
  if (!text.includes('GNU Lesser General Public License'))
    out.push('licence banner is not the GNU Lesser General Public License');
  if (/GNU General Public License as published/.test(text))
    out.push('licence banner says GNU General Public License (GPL build)');
  if (!/version 2\.1 of the License/.test(text))
    out.push('licence banner is not LGPL version 2.1 or later');
  return out;
}

export function parseEncoderNames(encodersOutput: string): string[] {
  const names: string[] = [];
  for (const line of encodersOutput.split(/\r?\n/)) {
    const m = /^\s*[VAS][A-Z.]{5}\s+(\S+)/.exec(line);
    if (m?.[1] && !line.includes(' = ')) names.push(m[1]);
  }
  return names;
}

export function checkEncoders(encodersOutput: string, target: TargetId): string[] {
  const names = parseEncoderNames(encodersOutput);
  const out: string[] = [];
  for (const req of REQUIRED_ENCODERS[target]) {
    if (!names.includes(req)) out.push(`missing encoder: ${req}`);
  }
  for (const n of names) {
    if (FORBIDDEN_ENCODER.test(n)) out.push(`forbidden encoder: ${n}`);
  }
  return out;
}

// --- linkage: the binary must depend only on OS libraries ------------------------------

// Linux: only glibc (built in an AlmaLinux 8 container, so GLIBC_2.28 is the floor) and the
// replaceable libopenh264 stub.
const LINUX_ALLOWED_NEEDED =
  /^(libc\.so\.6|libm\.so\.6|libpthread\.so\.0|libdl\.so\.2|librt\.so\.1|ld-linux-x86-64\.so\.2|libopenh264\.so\.\d+)$/;
const GLIBC_FLOOR = [2, 28] as const;

/** `objdumpP` = `objdump -p ffmpeg`, `objdumpT` = `objdump -T ffmpeg`. */
export function checkLinuxLinkage(
  objdumpP: string,
  objdumpT: string,
  opts: { skipGlibc?: boolean } = {},
): string[] {
  const out: string[] = [];
  for (const m of objdumpP.matchAll(/^\s*NEEDED\s+(\S+)/gm)) {
    const lib = m[1] ?? '';
    if (!LINUX_ALLOWED_NEEDED.test(lib)) out.push(`unexpected shared library: ${lib}`);
  }
  if (!/^\s*RUNPATH\s+\$ORIGIN\s*$/m.test(objdumpP))
    out.push('no RUNPATH $ORIGIN (the noopenh264 stub next to ffmpeg would not be found)');
  if (!opts.skipGlibc) {
    let newest: number[] = [0, 0];
    for (const m of objdumpT.matchAll(/GLIBC_(\d+)\.(\d+)/g)) {
      const v = [Number(m[1]), Number(m[2])];
      if (v[0]! > newest[0]! || (v[0] === newest[0] && v[1]! > newest[1]!)) newest = v;
    }
    const [maj, min] = newest as [number, number];
    if (maj > GLIBC_FLOOR[0] || (maj === GLIBC_FLOOR[0] && min > GLIBC_FLOOR[1]))
      out.push(`needs GLIBC_${maj}.${min} (newest allowed is GLIBC_2.28)`);
  }
  return out;
}

// Windows: system DLLs only. Media Foundation is loaded with LoadLibrary at run time, so a
// static import of it would stop ffmpeg.exe from starting on Windows N/KN editions.
const WIN_ALLOWED_DLL =
  /^(kernel32|user32|advapi32|shell32|ole32|oleaut32|bcrypt|ws2_32|gdi32|msvcrt|ucrtbase|shlwapi|psapi|secur32|crypt32|dwrite|vfw32|api-ms-win-[a-z0-9-]+)\.dll$/i;
const WIN_MF_DLL = /^(mfplat|mf|mfuuid|mfreadwrite|evr)\.dll$/i;

/** `objdumpP` = `x86_64-w64-mingw32-objdump -p ffmpeg.exe`. */
export function checkWindowsImports(objdumpP: string): string[] {
  const dlls = [...objdumpP.matchAll(/DLL Name:\s*(\S+)/g)].map((m) => m[1] ?? '');
  if (dlls.length === 0) return ['no DLL imports found (wrong input?)'];
  const out: string[] = [];
  for (const d of new Set(dlls)) {
    if (WIN_MF_DLL.test(d))
      out.push(`Media Foundation must load at run time, not as a static import: ${d}`);
    else if (!WIN_ALLOWED_DLL.test(d)) out.push(`unexpected DLL import: ${d}`);
  }
  return out;
}

/** `otoolL` = `otool -L ffmpeg`, `lipoArchs` = `lipo -archs ffmpeg`. */
export function checkMacLinkage(
  otoolL: string,
  lipoArchs: string,
  expectArch: 'arm64' | 'x86_64',
): string[] {
  const out: string[] = [];
  for (const m of otoolL.matchAll(/^\s+(\/\S+)\s+\(/gm)) {
    const lib = m[1] ?? '';
    if (!lib.startsWith('/usr/lib/') && !lib.startsWith('/System/Library/'))
      out.push(`non-system library: ${lib}`);
  }
  const archs = lipoArchs.trim();
  if (archs !== expectArch) out.push(`architectures are "${archs}", expected only ${expectArch}`);
  return out;
}

function run(file: string, args: string[]): Promise<string> {
  return new Promise((res, rej) => {
    execFile(
      file,
      args,
      { windowsHide: true, timeout: 60_000, maxBuffer: 8 * 1024 * 1024, encoding: 'utf8' },
      (err, stdout, stderr) => {
        if (err) rej(new Error(`${file} ${args.join(' ')} failed`, { cause: err }));
        else res(stdout + stderr);
      },
    );
  });
}

export interface CheckOptions {
  /** Run the binaries (licence, buildconf, encoders). Off when they can't run here. */
  run?: boolean;
  /** Inspect shared-library dependencies with objdump / otool. */
  linkage?: boolean;
  /** Local WSL builds have a newer glibc than the release container. */
  skipGlibc?: boolean;
}

async function linkageViolations(file: string, target: TargetId, skipGlibc: boolean) {
  if (target === 'linux-x64') {
    return checkLinuxLinkage(
      await run('objdump', ['-p', file]),
      await run('objdump', ['-T', file]),
      {
        skipGlibc,
      },
    );
  }
  if (target === 'win32-x64') {
    return checkWindowsImports(
      await run(process.env.OBJDUMP ?? 'x86_64-w64-mingw32-objdump', ['-p', file]),
    );
  }
  const arch = target === 'darwin-x64' ? 'x86_64' : 'arm64';
  return checkMacLinkage(
    await run('otool', ['-L', file]),
    await run('lipo', ['-archs', file]),
    arch,
  );
}

export async function checkBuildDir(
  dir: string,
  target: TargetId,
  opts: CheckOptions = { run: true },
): Promise<string[]> {
  const exe = target === 'win32-x64' ? '.exe' : '';
  const ffmpeg = join(dir, `ffmpeg${exe}`);
  const ffprobe = join(dir, `ffprobe${exe}`);
  const out: string[] = [];
  if (opts.run !== false) {
    out.push(...checkBuildconf(await run(ffmpeg, ['-hide_banner', '-buildconf'])));
    out.push(...checkLicense(await run(ffmpeg, ['-hide_banner', '-L'])));
    out.push(...checkEncoders(await run(ffmpeg, ['-hide_banner', '-encoders']), target));
    // ffprobe is built from the same configure run; check it is LGPL too.
    out.push(
      ...checkLicense(await run(ffprobe, ['-hide_banner', '-L'])).map((v) => `ffprobe: ${v}`),
    );
  }
  if (opts.linkage) {
    for (const f of [ffmpeg, ffprobe]) {
      const name = f.split(/[\\/]/).pop() ?? f;
      out.push(
        ...(await linkageViolations(f, target, opts.skipGlibc ?? false)).map(
          (v) => `${name}: ${v}`,
        ),
      );
    }
  }
  return out;
}

function parseArgs(argv: string[]): { dir: string; target: TargetId; opts: CheckOptions } {
  let dir = '';
  let target = '';
  const opts: CheckOptions = { run: true };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--dir') dir = argv[++i] ?? '';
    else if (a === '--target') target = argv[++i] ?? '';
    else if (a === '--linkage') opts.linkage = true;
    else if (a === '--linkage-only') Object.assign(opts, { linkage: true, run: false });
    else if (a === '--skip-glibc') opts.skipGlibc = true;
    else throw new Error(`Unknown argument: ${String(a)}`);
  }
  if (!dir) throw new Error('--dir is required');
  if (!(TARGETS as readonly string[]).includes(target))
    throw new Error(`--target must be one of ${TARGETS.join(', ')}`);
  return { dir, target: target as TargetId, opts };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  (async () => {
    const { dir, target, opts } = parseArgs(process.argv.slice(2));
    const violations = await checkBuildDir(dir, target, opts);
    for (const v of violations) console.error(`FAIL ${v}`);
    if (violations.length) process.exit(1);
    const what = [
      opts.run !== false && 'LGPL build, required encoders',
      opts.linkage && 'OS-only linkage',
    ];
    console.log(`ok ${target}: ${what.filter(Boolean).join(', ')}`);
  })().catch((err: unknown) => {
    console.error(err instanceof Error ? err.message : err);
    process.exit(1);
  });
}
