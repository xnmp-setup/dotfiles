# CLI reference (`scripts/image_gen.py`)

This file covers CLI mode, the OpenAI API route. Nano Banana 3 is the skill's default (see `SKILL.md`). Read this file when the user explicitly asks to use `scripts/image_gen.py` / CLI / API / model controls, including an explicit model choice.

`generate-batch` is a CLI subcommand in this fallback path. It is not a top-level mode of the skill.
The word `batch` in a user request is not CLI opt-in by itself.

## What this CLI does
- `generate`: generate a new image from a prompt
- `edit`: edit one or more existing images
- `generate-batch`: run many generation jobs from a JSONL file after the user explicitly chooses CLI/API/model controls

Real API calls require **network access** and an OpenAI API key. `--dry-run` does not require either. Prefer the bundled `scripts/generate_with_keyring.py` wrapper for live requests: it retrieves `service=openai` from the system keyring and passes the key only through the child process environment. It does not print or save the key. If keyring access is blocked by the sandbox, request the required escalation only after the user has authorized the API call. If the keyring item is missing or unavailable, stop and explain the access issue; never ask the user to paste the key.

## Quick start (works from any repo)
Use the persistent Python environment and stable skill paths:

```bash
export IMAGE_GEN_SKILL_ROOT="${CODEX_HOME:-$HOME/.codex}/skills/imagegen"
export IMAGE_GEN="$IMAGE_GEN_SKILL_ROOT/scripts/image_gen.py"
export IMAGE_GEN_KEYRING="$IMAGE_GEN_SKILL_ROOT/scripts/generate_with_keyring.py"
export IMAGE_GEN_PYTHON="$HOME/.local/share/imagegen/.venv/bin/python"
```

One-time setup (or repair if the environment is missing or imports fail):

```bash
uv venv "$HOME/.local/share/imagegen/.venv"
uv pip install --python "$IMAGE_GEN_PYTHON" openai pillow
```

Run subsequent requests directly with `"$IMAGE_GEN_PYTHON"`; do not use a temporary `uv run --with` environment or install packages on every run. Check imports without calling the API:

```bash
"$IMAGE_GEN_PYTHON" -c 'import openai; from PIL import Image'
```

For desktop wallpapers made with the OpenAI API, use `3440x1440`, `high` quality and PNG. Generate to a unique `output/imagegen/` filename, inspect and verify dimensions, then move only the selected image to `~/Pictures/Wallpaper/`. Keep `.prompt.txt` files in `output/imagegen/`. Honor explicit destinations and avoid overwriting existing wallpapers. See the local wallpaper workflow in `SKILL.md`.

## Quick start

Dry-run (no API call; no network required; does not require the `openai` package):

```bash
"$IMAGE_GEN_PYTHON" "$IMAGE_GEN_KEYRING" generate \
  --prompt "Test" \
  --out output/imagegen/test.png \
  --dry-run
```

Notes:
- One-off dry-runs print the API payload and the computed output path(s).
- Repo-local finals should live under `output/imagegen/`.

Generate (requires keyring access + network):

```bash
"$IMAGE_GEN_PYTHON" "$IMAGE_GEN_KEYRING" generate \
  --prompt "A cozy alpine cabin at dawn" \
  --size 1024x1024 \
  --out output/imagegen/alpine-cabin.png
```

Edit:

```bash
"$IMAGE_GEN_PYTHON" "$IMAGE_GEN_KEYRING" edit \
  --image input.png \
  --prompt "Replace only the background with a warm sunset" \
  --out output/imagegen/sunset-edit.png
```

## Guardrails
- Use `scripts/generate_with_keyring.py` for live requests. Use `scripts/image_gen.py` directly for dry-runs or when the caller intentionally supplies an authorized API environment.
- Do **not** create one-off runners (for example `gen_images.py`) unless the user explicitly asks for a custom wrapper.
- Do not modify the CLI during an image job. Explicit skill-maintenance requests may update and validate it.
- Use `gpt-image-2.5-flare` by default for generation. Use `gpt-image-2.5-sunburst` when editing precision is central. Preserve an explicitly requested model.

## Defaults
- Model: `gpt-image-2.5-flare`
- Supported model family for this CLI: GPT Image models (`gpt-image-*`)
- Size: `auto`
- Quality: `medium`
- Output format: `png`
- Default one-off output path: `output/imagegen/output.png`
- Background: unspecified unless `--background` is set

## gpt-image-2.5-flare size and model guidance

`gpt-image-2.5-flare` is the default model for new CLI fallback work.

- Use `--quality low` for fast drafts, thumbnails, and quick iterations.
- Use `--quality medium`, `--quality high`, or `--quality auto` for final assets, dense text, diagrams, identity-sensitive edits, and high-resolution outputs.
- Square images are typically fastest. Use `--size 1024x1024` for quick square drafts.
- If the user asks for 4K-style output, use `--size 3840x2160` for landscape or `--size 2160x3840` for portrait.
- Omit `--input-fidelity` with GPT Image 2/2.5; use model defaults.
- Both GPT Image 2.5 models support `--background transparent` with PNG or WebP.

Popular `gpt-image-2.5-flare` sizes:
- `1024x1024`
- `1536x1024`
- `1024x1536`
- `2048x2048`
- `2048x1152`
- `3840x2160`
- `2160x3840`
- `auto`

`gpt-image-2.5-flare` size constraints:
- max edge `<= 3840px`
- both edges multiples of `16px`
- long edge to short edge ratio `<= 3:1`
- total pixels between `655,360` and `8,294,400`
- outputs above `2560x1440` total pixels are experimental

Fast draft:

```bash
"$IMAGE_GEN_PYTHON" "$IMAGE_GEN_KEYRING" generate \
  --prompt "A product thumbnail of a matte ceramic mug on a stone surface" \
  --quality low \
  --size 1024x1024 \
  --out output/imagegen/mug-draft.png
```

Final 2K landscape:

```bash
"$IMAGE_GEN_PYTHON" "$IMAGE_GEN_KEYRING" generate \
  --prompt "A polished landing-page hero image of a matte ceramic mug on a stone surface" \
  --quality high \
  --size 2048x1152 \
  --out output/imagegen/mug-hero.png
```

4K landscape:

```bash
"$IMAGE_GEN_PYTHON" "$IMAGE_GEN_KEYRING" generate \
  --prompt "A detailed architectural visualization at golden hour" \
  --size 3840x2160 \
  --quality high \
  --out output/imagegen/architecture-4k.png
```

Native transparent output:

```bash
"$IMAGE_GEN_PYTHON" "$IMAGE_GEN_KEYRING" generate \
  --model gpt-image-2.5-flare \
  --prompt "A clean product cutout on a transparent background" \
  --background transparent \
  --output-format png \
  --out output/imagegen/product-cutout.png
```

Preserve the generated alpha channel and inspect it on a checkerboard or contrasting background.

## Quality, input fidelity, and masks (CLI fallback only)
These are explicit CLI controls. They are not built-in `image_gen` tool arguments.

- `--quality` works for all subcommands. GPT Image 2.5 supports `low|medium|high|xhigh|max|auto`; older models support `low|medium|high|auto`.
- `--input-fidelity` is **edit-only** for legacy models. Omit it for GPT Image 2/2.5.
- `--mask` is **edit-only**

Example:

```bash
"$IMAGE_GEN_PYTHON" "$IMAGE_GEN_KEYRING" edit \
  --model gpt-image-2.5-sunburst \
  --image input.png \
  --prompt "Change only the background" \
  --quality high \
  --out output/imagegen/background-edit.png
```

Mask notes:
- For multi-image edits, pass repeated `--image` flags. Their order is meaningful, so describe each image by index and role in the prompt.
- The CLI accepts a single `--mask`.
- Image and mask must be the same size and format and each under 50MB.
- Masks must include an alpha channel.
- If multiple input images are provided, the mask applies to the first image.
- Masking is prompt-guided; do not promise exact pixel-perfect mask boundaries.
- Use a PNG mask when possible; the script treats mask handling as best-effort and does not perform full preflight validation beyond file checks/warnings.
- In the edit prompt, repeat invariants (`change only the background; keep the subject unchanged`) to reduce drift.

## Output handling
- Use `tmp/imagegen/` for temporary JSONL inputs or scratch files.
- Use `output/imagegen/` for project outputs and wallpaper staging. After inspection, move only final desktop wallpaper images to `~/Pictures/Wallpaper/` unless the user specified another destination. Keep prompt files in `output/imagegen/`.
- Reruns fail if a target file already exists unless you pass `--force`.
- `--out-dir` changes one-off naming to `image_1.<ext>`, `image_2.<ext>`, and so on.
- Downscaled copies use the default suffix `-web` unless you override it.

## Common recipes

Generate with augmentation fields:

```bash
"$IMAGE_GEN_PYTHON" "$IMAGE_GEN_KEYRING" generate \
  --prompt "A minimal hero image of a ceramic coffee mug" \
  --use-case "product-mockup" \
  --style "clean product photography" \
  --composition "wide product shot with usable negative space for page copy" \
  --constraints "no logos, no text" \
  --out output/imagegen/mug-hero.png
```

Generate + also write a downscaled copy for fast web loading:

```bash
"$IMAGE_GEN_PYTHON" "$IMAGE_GEN_KEYRING" generate \
  --prompt "A cozy alpine cabin at dawn" \
  --size 1024x1024 \
  --downscale-max-dim 1024 \
  --out output/imagegen/alpine-cabin.png
```

Generate multiple prompts concurrently (async batch):

```bash
mkdir -p tmp/imagegen output/imagegen/batch
cat > tmp/imagegen/prompts.jsonl << 'EOF'
{"prompt":"Cavernous hangar interior with a compact shuttle parked near the center","use_case":"stylized-concept","composition":"wide-angle, low-angle","lighting":"volumetric light rays through drifting fog","constraints":"no logos or trademarks; no watermark","size":"1536x1024"}
{"prompt":"Gray wolf in profile in a snowy forest","use_case":"photorealistic-natural","composition":"eye-level","constraints":"no logos or trademarks; no watermark","size":"1024x1024"}
EOF

"$IMAGE_GEN_PYTHON" "$IMAGE_GEN_KEYRING" generate-batch \
  --input tmp/imagegen/prompts.jsonl \
  --out-dir output/imagegen/batch \
  --concurrency 5

rm -f tmp/imagegen/prompts.jsonl
```

Notes:
- `generate-batch` requires `--out-dir`.
- generate-batch requires --out-dir.
- Use `--concurrency` to control parallelism (default `5`).
- Per-job overrides are supported in JSONL (for example `size`, `quality`, `background`, `output_format`, `output_compression`, `moderation`, `n`, `model`, `out`, and prompt-augmentation fields).
- `--n` generates multiple variants for a single prompt; `generate-batch` is for many different prompts.
- In batch mode, per-job `out` is treated as a filename under `--out-dir`.
- For many requested deliverable assets, provide one prompt/job per distinct asset and use semantic filenames when possible.

## CLI notes
- GPT Image 2.5 Flare/Sunburst and GPT Image 2 (including dated snapshots) support flexible constrained sizes; earlier models support `1024x1024`, `1536x1024`, `1024x1536`, or `auto`.
- Native transparent outputs are supported by both GPT Image 2.5 models and require PNG or WebP.
- All subcommands support `--prompt-file`, `--output-compression`, `--moderation`, `--force`, and `--no-augment`. `--max-attempts` and `--fail-fast` apply only to `generate-batch`; confirm options with the subcommand’s `--help`.
- This CLI is intended for GPT Image models. Do not assume older non-GPT image-model behavior applies here.

Use an explicit `--size` for exact wallpaper or asset dimensions. `auto` can return smaller output. Inspect actual dimensions before use.

Current model selection: [OpenAI image-generation guide](https://developers.openai.com/api/docs/guides/image-generation).

## See also
- API parameter quick reference for fallback CLI mode: `references/image-api.md`
- Prompt examples shared across both top-level modes: `references/sample-prompts.md`
- Network/sandbox notes for fallback CLI mode: `references/codex-network.md`
- Built-in-first transparent image workflow: `SKILL.md`
