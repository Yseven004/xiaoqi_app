# Official Genkit context compression

Direct runtime dependencies (reviewed 2026-11-05):

- `@genkit-ai/middleware` **0.12.0**, Apache-2.0. The unmodified `contextCompression` middleware owns truncation, summary boundaries, tool request/response pairing and compression metadata.
- `genkit` **1.44.0**, Apache-2.0, required peer dependency.
- Node 24, shared with the existing sandbox image's base family. npm dependencies are locked by `package-lock.json`, installed in CI, and included in the prebuilt server image. Production does not install packages or build them.

Sources: [official middleware documentation](https://genkit.dev/docs/js/middleware/), [upstream implementation](https://github.com/genkit-ai/genkit/blob/main/js/plugins/middleware/src/context-compression.ts), [release notes](https://github.com/genkit-ai/genkit/releases/tag/genkit%401.44.0).

`compress.mjs` is only a stdio adapter around the package's public `instantiate`, `generate` and `model` hooks. It returns both the original transcript with official compression metadata and the inference view. It never executes tools or opens a public endpoint. The Dart host performs summary calls through its existing model client, cancellation and budget limits; no credentials are sent to the Node process.

The soft threshold is capped at 80,000 estimated input tokens. The Dart host can lower it for the selected model after reserving the requested output and accounting for resolved tools. After all middleware has assembled the inference view, a final guard estimates its size, including system instructions, tool results, images and source references. It uses the provider's input usage to calibrate later estimates on this route within the turn. When shortening older tool results saves at least 30% and brings the estimate below the threshold, the official middleware skips model summarization. The summary strategy normally retains eight recent messages and may retain only two during severe overshoot. Original messages and receipts remain in session state. A failed summary uses the official fallback. When the final view still exceeds the available context, the host gives the user a way to narrow the input before retrying.

The adapter avoids starting Node for requests that the pinned middleware would pass through unchanged. Recheck this condition when changing package versions, thresholds, tool caps or message handling. Dart's `history_context.dart` removes stale skill instructions from the model view, preserves the actual receipts in session history, and restores any current user request or correction lost to automatic summarization. It never inserts simulated tool calls, executes actions, or stores an independent transcript. See [verification and API mapping](../../../docs/plans/2026-12-14-pi-context.md).
