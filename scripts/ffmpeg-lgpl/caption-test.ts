// Tamil + Hindi caption test and H.264/AAC encode test for an LGPL FFmpeg build.
//
//   tsx scripts/ffmpeg-lgpl/caption-test.ts --dir <ffmpeg folder> --target <id> --out <folder>
//       [--golden <folder>] [--write-golden | --no-golden] [--library-path <folder with libopenh264.so.8>]
//
// --no-golden skips the golden comparison (first CI run, before a human has approved goldens).
//
// It renders every line of fixtures/captions.ass with libass (fonts from fixtures/fonts only),
// once with complex shaping (HarfBuzz) and once with simple shaping. Wrong shaping still draws
// pixels, so the test checks two things: complex and simple frames differ (HarfBuzz is really
// in use), and the complex frame matches a golden frame a human has checked once
// (contact-sheet.png). Then it encodes a 5 s clip with the captions burned in, using the
// platform H.264 encoder and FFmpeg's native AAC encoder.
import { execFile } from 'node:child_process';
import { copyFile, mkdir, readdir } from 'node:fs/promises';
import { existsSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { TARGETS, type TargetId } from './check-build';

export const LINE_IDS = ['ta-1', 'ta-2', 'hi-1', 'hi-2', 'mixed'] as const;
export const THRESHOLDS = {
  /** Complex vs simple shaping must differ at least this much (SSIM below this). */
  maxSimpleVsComplex: 0.97,
  /** Complex frame vs golden frame (fonts are bundled, so only anti-aliasing differs). */
  minGolden: 0.97,
};

export interface CaptionLineResult {
  id: string;
  ssimSimpleVsComplex: number;
  ssimToGolden: number | null;
}
export interface CaptionReport {
  lines: CaptionLineResult[];
  encode: { videoCodec: string; audioCodec: string; durationSec: number } | null;
  contactSheet: string;
}

const here = dirname(fileURLToPath(import.meta.url));
const FIXTURES = join(here, 'fixtures');
// The text band of the 1280x720 frame (every caption line is one centred line).
const CROP = 'crop=1280:240:0:240';

export function h264Args(target: TargetId): string[] {
  switch (target) {
    case 'win32-x64':
      return ['-c:v', 'h264_mf', '-b:v', '4M', '-pix_fmt', 'nv12'];
    case 'darwin-arm64':
    case 'darwin-x64':
      // CI Macs are VMs without a hardware encoder; allow VideoToolbox's software path.
      return ['-c:v', 'h264_videotoolbox', '-allow_sw', '1', '-b:v', '4M', '-pix_fmt', 'yuv420p'];
    case 'linux-x64':
      return ['-c:v', 'libopenh264', '-b:v', '4M', '-pix_fmt', 'yuv420p'];
  }
}

export function parseSsimAll(stderr: string): number {
  const m = /SSIM .*All:([0-9.]+)/.exec(stderr);
  if (!m?.[1]) throw new Error('no SSIM value in ffmpeg output');
  return Number.parseFloat(m[1]);
}

interface RunOpts {
  cwd: string;
  env?: NodeJS.ProcessEnv;
}

function run(
  file: string,
  args: string[],
  o: RunOpts,
): Promise<{ stdout: string; stderr: string }> {
  return new Promise((res, rej) => {
    execFile(
      file,
      args,
      {
        cwd: o.cwd,
        env: o.env ?? process.env,
        windowsHide: true,
        timeout: 120_000,
        maxBuffer: 16 * 1024 * 1024,
        encoding: 'utf8',
      },
      (err, stdout, stderr) => {
        if (err) rej(new Error(`${file} ${args.join(' ')} failed:\n${stderr}`, { cause: err }));
        else res({ stdout, stderr });
      },
    );
  });
}

async function ssim(ffmpeg: string, a: string, b: string, o: RunOpts): Promise<number> {
  const { stderr } = await run(
    ffmpeg,
    [
      '-hide_banner',
      '-i',
      a,
      '-i',
      b,
      '-lavfi',
      `[0:v]${CROP}[a];[1:v]${CROP}[b];[a][b]ssim`,
      '-f',
      'null',
      '-',
    ],
    o,
  );
  return parseSsimAll(stderr);
}

export async function runCaptionTest(opts: {
  dir: string;
  target: TargetId;
  outDir: string;
  goldenDir?: string;
  /** Folder put first on LD_LIBRARY_PATH (Linux: Cisco's libopenh264.so.8). */
  libraryPath?: string;
}): Promise<CaptionReport> {
  const exe = opts.target === 'win32-x64' ? '.exe' : '';
  const ffmpeg = resolve(opts.dir, `ffmpeg${exe}`);
  const ffprobe = resolve(opts.dir, `ffprobe${exe}`);
  const out = resolve(opts.outDir);
  // Filter arguments can't hold Windows drive paths safely, so ffmpeg runs inside `out` and
  // the subtitle file and fonts are copied there under plain relative names.
  await mkdir(join(out, 'fonts'), { recursive: true });
  await copyFile(join(FIXTURES, 'captions.ass'), join(out, 'captions.ass'));
  for (const f of await readdir(join(FIXTURES, 'fonts'))) {
    if (f.endsWith('.ttf')) await copyFile(join(FIXTURES, 'fonts', f), join(out, 'fonts', f));
  }
  const env = { ...process.env };
  if (opts.libraryPath) {
    env.LD_LIBRARY_PATH = [resolve(opts.libraryPath), env.LD_LIBRARY_PATH]
      .filter(Boolean)
      .join(':');
  }
  const o: RunOpts = { cwd: out, env };
  const q = ['-hide_banner', '-loglevel', 'error', '-y'];
  // Black 1280x720 at 2 fps for 5 s: odd frames sit at t = 0.5, 1.5, ... (one per caption line).
  const black = ['-f', 'lavfi', '-i', 'color=c=black:s=1280x720:r=2:d=5'];
  const assFilter = (shaping: string): string =>
    `ass=captions.ass:fontsdir=fonts:shaping=${shaping},select=mod(n\\,2)`;

  for (const shaping of ['complex', 'simple']) {
    await run(
      ffmpeg,
      [...q, ...black, '-vf', assFilter(shaping), '-fps_mode', 'passthrough', `${shaping}-%d.png`],
      o,
    );
  }
  await run(
    ffmpeg,
    [
      ...q,
      ...black,
      '-vf',
      `${assFilter('complex')},tile=1x5`,
      '-frames:v',
      '1',
      'contact-sheet.png',
    ],
    o,
  );

  const lines: CaptionLineResult[] = [];
  for (const [i, id] of LINE_IDS.entries()) {
    const frame = `complex-${i + 1}.png`;
    const golden = opts.goldenDir ? join(resolve(opts.goldenDir), `${id}.png`) : null;
    lines.push({
      id,
      ssimSimpleVsComplex: await ssim(ffmpeg, frame, `simple-${i + 1}.png`, o),
      ssimToGolden: golden && existsSync(golden) ? await ssim(ffmpeg, frame, golden, o) : null,
    });
  }

  let encode: CaptionReport['encode'] = null;
  if (opts.target !== 'linux-x64' || opts.libraryPath) {
    await run(
      ffmpeg,
      [
        ...q,
        ...['-f', 'lavfi', '-i', 'color=c=0x202020:s=1280x720:r=30:d=5'],
        ...['-f', 'lavfi', '-i', 'sine=frequency=440:duration=5'],
        ...['-vf', 'ass=captions.ass:fontsdir=fonts'],
        ...h264Args(opts.target),
        ...['-c:a', 'aac', '-b:a', '160k', '-shortest', '-movflags', '+faststart', 'sample.mp4'],
      ],
      o,
    );
    const { stdout } = await run(
      ffprobe,
      [
        '-v',
        'error',
        '-show_entries',
        'stream=codec_name,codec_type:format=duration',
        '-of',
        'json',
        'sample.mp4',
      ],
      o,
    );
    const probed = JSON.parse(stdout) as {
      streams: { codec_name: string; codec_type: string }[];
      format: { duration: string };
    };
    encode = {
      videoCodec: probed.streams.find((s) => s.codec_type === 'video')?.codec_name ?? '',
      audioCodec: probed.streams.find((s) => s.codec_type === 'audio')?.codec_name ?? '',
      durationSec: Number.parseFloat(probed.format.duration),
    };
  }
  return { lines, encode, contactSheet: join(out, 'contact-sheet.png') };
}

function failures(r: CaptionReport, target: TargetId, requireGolden: boolean): string[] {
  const out: string[] = [];
  for (const l of r.lines) {
    if (l.id !== 'mixed' && l.ssimSimpleVsComplex >= THRESHOLDS.maxSimpleVsComplex)
      out.push(`${l.id}: complex and simple shaping look the same (SSIM ${l.ssimSimpleVsComplex})`);
    if (l.ssimToGolden === null) {
      if (requireGolden) out.push(`${l.id}: no golden frame`);
    } else if (l.ssimToGolden < THRESHOLDS.minGolden)
      out.push(`${l.id}: differs from the golden frame (SSIM ${l.ssimToGolden})`);
  }
  if (r.encode) {
    if (r.encode.videoCodec !== 'h264')
      out.push(`video codec ${r.encode.videoCodec}, expected h264`);
    if (r.encode.audioCodec !== 'aac') out.push(`audio codec ${r.encode.audioCodec}, expected aac`);
    if (Math.abs(r.encode.durationSec - 5) > 0.1)
      out.push(`duration ${r.encode.durationSec}, expected 5`);
  } else if (target !== 'linux-x64') {
    out.push('no encode result');
  }
  return out;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  (async () => {
    const a = process.argv.slice(2);
    const arg = (name: string): string | undefined => {
      const i = a.indexOf(name);
      return i >= 0 ? a[i + 1] : undefined;
    };
    const dir = arg('--dir');
    const target = arg('--target') as TargetId | undefined;
    const outDir = arg('--out');
    if (!dir || !outDir || !target || !(TARGETS as readonly string[]).includes(target))
      throw new Error(
        'usage: caption-test.ts --dir <ffmpeg folder> --target <id> --out <folder> [...]',
      );
    const goldenDir = arg('--golden') ?? join(FIXTURES, 'golden');
    const report = await runCaptionTest({
      dir,
      target,
      outDir,
      goldenDir: a.includes('--write-golden') || a.includes('--no-golden') ? undefined : goldenDir,
      libraryPath: arg('--library-path'),
    });
    if (a.includes('--write-golden')) {
      await mkdir(goldenDir, { recursive: true });
      for (const [i, id] of LINE_IDS.entries())
        await copyFile(join(resolve(outDir), `complex-${i + 1}.png`), join(goldenDir, `${id}.png`));
      console.log(
        `golden frames written to ${goldenDir}: check ${report.contactSheet} by eye first`,
      );
    }
    console.log(JSON.stringify(report, null, 2));
    const fails = a.includes('--write-golden')
      ? []
      : failures(report, target, !a.includes('--no-golden'));
    for (const f of fails) console.error(`FAIL ${f}`);
    if (fails.length) process.exit(1);
  })().catch((err: unknown) => {
    console.error(err instanceof Error ? err.message : err);
    process.exit(1);
  });
}
