# Mica performance review

## 1.0.5: memory used by already-opened tabs

The three-empty-tab report exposed a different allocation cost from unopened
restored tabs. Every opened terminal retained its own Metal renderer, including
CPU/GPU glyph atlases and drawing surfaces, after being hidden.

Mica now releases the renderer for hidden tabs and focused-away split panes. The
PTY, shell, terminal state, selection, and scrollback remain alive. Visible panes
recreate their renderer when shown. Settings changes do not allocate renderers for
hidden tabs. This uses SwiftTerm's existing renderer API; no engine fork or new
dependency was needed.

The isolated `--memory-test` diagnostic uses real `zsh -f` shells and Metal at
960 × 640, a 14-point system monospace font, and 10,000 scrollback lines. The
following are physical-footprint samples from `TASK_VM_INFO.phys_footprint`,
not the resident-size delta used by the earlier unopened-tab benchmark.

| Physical footprint | 1.0.4 | 1.0.5 release |
| --- | ---: | ---: |
| One opened tab | 45.49 MiB | 45.55 MiB |
| Two opened tabs | 64.03 MiB | 46.66 MiB |
| Three opened tabs | 82.80 MiB | 47.45 MiB |
| Three tabs after 18 switches | 102.06 MiB | 50.13 MiB |
| Two simultaneously visible split panes | 101.49 MiB | 51.42 MiB |
| After closing the extra split | 95.81 MiB | 45.05 MiB |

These are single runs on this Mac, not a guarantee of absolute memory use on
other machines. The Mica process is measured, excluding child-shell processes.
More visible panes, scrollback content, images, fonts, window sizes, and allocator
or driver caches change the footprint. Closing a split releases its renderer;
the system need not immediately return every cached allocation.

Synchronous tab-switch setup averaged 2.21 ms before and 5.58 ms after; the new
maximum was 7.63 ms over 18 switches. This measures the window/controller work
before the subsequent GPU draw, not end-to-end input-to-display latency.

All eight diagnostic checks pass: background output, live shells, GPU rendering on the
selected tab and both visible split panes, and renderer release/restoration when
tabs switch or a split enters and leaves focus mode. It writes a JSON report to
`MICA_MEMORY_OUTPUT` (default `/tmp/mica-memory.json`) and exits automatically:

```sh
MICA_MEMORY_OUTPUT=/tmp/mica-memory.json ../Mica.app/Contents/MacOS/Mica --memory-test
```

Apple recommends reusing persistent Metal objects. Here the measured memory cost
justified releasing hidden renderer instances; measured switch setup remained
small with the existing API. Shared immutable pipelines remain a possible future
optimization if profiling identifies switch cost as a problem. See
[Apple's Metal resource guidance](https://developer.apple.com/library/archive/documentation/3DDrawing/Conceptual/MTLBestPracticesGuide/PersistentObjects.html).

## 1.0.4: unopened restored tabs and idle work

Measured on this Apple Silicon Mac on 20 October 2026. This release focuses on
restored tabs, unnecessary settings work, and hidden-window polling.

## Measured allocation improvement

The benchmark creates 64 unopened sessions in an optimized release test process,
with the normal 10,000-line scrollback setting. Each measurement starts after
`NSApplication.shared` is initialized. No shell, PTY, or GPU renderer is started.

| Incremental cost of 64 unopened sessions | 1.0.3 | 1.0.4 |
| --- | ---: | ---: |
| Resident memory increase | 32.25 MiB | 1.59 MiB |
| Construction time | 217.79 ms | 5.94 ms |

These are single fresh-process measurements using `proc_pidinfo` resident size
and a monotonic clock. They include framework initialization triggered by session
creation. They are not total app footprint, physical footprint, launch-time,
input-latency, or rendered-throughput measurements. Allocator and system state
affect the results. The deterministic regression check verifies that none of
the 64 sessions allocates a terminal view, including while closing them.

The main saving comes from deferring both terminal views and their exit/restart
controls. Once a tab is opened, its terminal is kept alive so its shell and
scrollback are preserved. Closing and reopening Mica does not resume processes.

Reproduce the allocation benchmark:

```sh
swift test -c release --filter PerformanceTests.testUnopenedSessionAllocation
```

The terminal engine still processed 100,000 ANSI lines (4.96 MiB) in approximately
0.051 seconds in the existing parser test. This checks parsing alone, without
drawing or PTY transfer; this release does not claim an improvement to parser
throughput.

## CPU and idle work

Directory polling is now created only while the window is visible and invalidated
when it becomes occluded or hidden. It resumes with an immediate refresh. This
removes the application's repeating directory-timer callbacks in those states.
It does not pause shell jobs or output parsing. No battery-life or overall CPU
percentage improvement is claimed without a longer energy trace.

Applying settings skips the font setter when the font is unchanged. SwiftTerm's
setter rebuilds font state and clears the selection even for an equal font.
Scrollback resizing is likewise skipped when its limit has not changed. New
terminal views read the current settings when they are first allocated.

## Research and decisions

- **React to visibility rather than continuing idle polling.** Apple recommends
  stopping work that no longer benefits hidden windows and invalidating unused
  timers. Applied to directory polling. A low-frequency timer remains useful for
  tracking a visible shell's current directory without requiring shell hooks;
  filesystem-change notifications do not report a process changing directory.
  Sources: [window visibility](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/WorkWhenVisible.html),
  [timer efficiency](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/Timers.html).
- **Scan text in batches rather than interpreting every byte individually.**
  Ghostty documents gains from SIMD scanning and precomputed character-width
  lookup. Mica's vendored SwiftTerm already has a `SIMD16<UInt8>` byte scanner,
  Unicode-width tables, and buffered parsing, so another scanner was unnecessary.
  Ghostty's published speedups describe its own implementation and do not predict
  Mica's results. Source: [Ghostty Devlog 006](https://mitchellh.com/writing/ghostty-devlog-006).
- **Reuse GPU resources rather than allocating on every frame.** Apple recommends
  persistent pipelines and reusable buffers. Mica already selects SwiftTerm's
  per-row persistent buffers, glyph caching, and damage-driven rendering, with
  parsing and rendering off the main thread. These paths remain in place.
  Source: [Metal persistent objects](https://developer.apple.com/library/archive/documentation/3DDrawing/Conceptual/MTLBestPracticesGuide/PersistentObjects.html).

At the time of the 1.0.4 review, two possibilities merited profiling: sharing immutable Metal
pipelines across panes and shipping precompiled shaders to avoid runtime shader
compilation. Both touch the renderer or build pipeline. The later 1.0.5 investigation
measured the tradeoff of releasing background-tab renderers; its results appear
above. No engine migration or additional dependency was needed.

## Validation

Eight native tests pass, including deferred allocation, current settings on first
access, stable view identity, preserving selection on unchanged settings, real PTY
execution, job detection, resize, Unicode/ANSI behavior, and bounded history.
All 36 isolated native integration checks pass in the release app, covering real
shell, split, exit/restart, and visibility-driven directory polling behavior.
