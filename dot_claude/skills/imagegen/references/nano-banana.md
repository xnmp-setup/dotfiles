# Nano Banana / Google Gemini

The default provider for this skill, and the way to make 4K images. The workflow was tested on 2026-10-11 and its settings rechecked against Google's documentation on 2026-12-23; verify current model availability before a paid request.

## Credential and model discovery

- Key lookup order: (1) the `GEMINI_API_KEY` environment variable if set and non-empty (the only option where `secret-tool` is unavailable, e.g. macOS/WSL); (2) the keyring selector `service=gemini-api`; (3) `service=gemini-cli-api-key`. Retrieve keyring entries with `secret-tool lookup service <selector>` (needs access to the desktop keyring; a sandbox may block it), capturing stdout within the calling process. Never display or save the secret, include it in command-line arguments, or ask for it in chat. Redact it from any provider error text. If none yield a key, say so and follow the no-key rules under Provider selection in `SKILL.md`.
- If the user needs to store a key, have them export `GEMINI_API_KEY` or run `secret-tool store --label="Gemini API key" service gemini-api key api-key` (the shell startup looks it up by both attributes) in their terminal and paste it at the password prompt.
- Authenticate to Google using the `x-goog-api-key` header. Use `GET https://generativelanguage.googleapis.com/v1beta/models` to check accessible image models. Do not dump unrelated credentials or silently substitute a different provider.
- Default: **Nano Banana 3**, model ID `gemini-nano-banana-3`, the user's preferred model. Nano Banana Pro is a distinct model (`gemini-3-pro-image`); Nano Banana 2 uses `gemini-3.1-flash-image`. Preserve a user's explicit choice and verify availability rather than assuming aliases are interchangeable.

## REST generation

Submit `POST https://generativelanguage.googleapis.com/v1beta/interactions` with `x-goog-api-key` authentication and JSON content type:

```json
{
  "model": "gemini-nano-banana-3",
  "input": "The saved scene description",
  "response_format": {
    "type": "image",
    "aspect_ratio": "21:9",
    "image_size": "4K"
  },
  "store": false
}
```

- `image_size` is case-sensitive. Nano Banana 3 supports `1K`, `2K`, `4K` and `8K` (lowercase is rejected). Use `4K` for wallpapers and any 4K request, and `8K` only when asked, as it costs more. Always set it: output is smaller by default. These tiers do not accept an arbitrary exact 3440x1440 size.
- `store=false` avoids retaining an Interaction for later conversational retrieval. It does not assert that Google performs no other service processing or retention.
- For references/edits, `input` can contain an ordered array of text and image content blocks, with base64 `data` and `mime_type`. Assign each reference a role. The standing authorization in `SKILL.md` covers uploading images the user attached or identified for the task. A local image is sent as `{"type": "image", "mime_type": "image/jpeg", "data": "<base64>"}` after the `text` block.
- In the REST response, inspect `steps` with `type="model_output"`, then their `content` blocks with `type="image"`. Decode base64 `data` and honor `mime_type` when choosing the native file extension. The SDK convenience property `output_image` is not a top-level REST response field.
- For a transparent background, add `"background": "transparent"` and `"mime_type": "image/png"` to `response_format`. Only Nano Banana 3 supports this, and JPEG is rejected.
- If there is no image block, report the failure/status rather than claiming generation succeeded. Do not automatically repeat a paid request after an uncertain timeout.
- Inspect actual output dimensions and format. Documented `4K` sizes are 6122x2624 at `21:9` and 5440x3060 at `16:9`; a `4K`, `21:9` test in October returned a 6336x2688 JPEG, and a `4K`, `16:9` extension of a local photo on 2026-12-23 returned 5440x3060 in about 30 seconds. Allow a few minutes before timing out. Preserve the native image and create a 3440x1440 PNG with a minimal aspect-ratio crop and downsampling, following the main skill's staging and save rules. Do not label the native JPEG as PNG or say the delivered size was generated natively.
- Save model, prompt, requested settings, native/delivered dimensions and returned usage counters in metadata. Usage tokens alone are not an invoice; use current pricing to label any cost calculation as an estimate. Do not claim a remaining account balance without querying a supported billing source.

## Sources

- [Image generation and model selection](https://ai.google.dev/gemini-api/docs/image-generation)
- [Interactions REST request and response schema](https://ai.google.dev/api/interactions-api)
- [Model discovery](https://ai.google.dev/api/models)
- [Current pricing](https://ai.google.dev/gemini-api/docs/pricing)
