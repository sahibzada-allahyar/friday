# Measurements from the official videos

The [December 14 overview](https://openai.com/index/meet-skydive/) embeds four Vimeo videos plus the [launch stream](https://www.youtube.com/watch?v=suIHOhNhgao). The research copies decoded successfully with ffprobe. Supply your own permitted local files for analysis. The source repository excludes recordings and private manifests. These results describe what the videos show. They are independent of Takeoff test results.

## Selecting a changing target

The [evaluation clip](https://openai.com/index/meet-skydive/) shows three 16 × 16 grids. Each has one bright blue cell and a running score. At 61.9 s the final scorecards give a 60 s duration, hit count, hits per minute and average reaction. The matching counts in the next table come from independent frame analysis of the first 60 s.

| Lane | Published hits in 60 s | Published mean reaction | Measured cell changes | First change | Mean interval | Median interval | p95 interval |
|---|---:|---:|---:|---:|---:|---:|---:|
| Earlier ChatGPT computer use | 12 | 4,656 ms | 12 | 4,467 ms | 4,660 ms | 4,467 ms | 6,833 ms |
| Skydive Default | 210 | 276 ms | 210 | 233 ms | 285 ms | 267 ms | 383 ms |
| Skydive Fastest | 322 | 178 ms | 322 | 183 ms | 186 ms | 183 ms | 217 ms |

The displayed reaction figures imply relative improvements of 16.87× and 26.16×, consistent with the rounded speedups in the [launch comparison](https://openai.com/index/meet-skydive/#a-new-era-of-computing). The visible rates are **3.50 and 5.37 successful selections per second**. The earlier comparator in this task is a different product mode. The ratios do not measure general workflow speed.

The [analysis](../Benchmarks/reference_grid.py) decodes 3,600 frames at 60 fps. It samples downscaled cell centers in all three lanes. An unambiguous new winning cell marks a transition. It skips ambiguous frames, which affected 85 frames in the earlier lane and 2 and 6 in the two Skydive lanes. Each interval starts on the preceding visible target, including the initial one, and ends at the first frame showing its replacement. The unfinished final target is excluded. Nearest-rank percentiles use these intervals. Machine-readable results include the video digest.

The visible interval includes the replacement of a target. The reported reaction may end earlier. Individual timestamps are quantized to 16.7 ms, with additional uncertainty around ambiguous frames and editing. The scorecards do not show misses, absolute first-request latency, network conditions or run-to-run variance. A custom tracker can match this one task without demonstrating general planning, speech, or cross-app performance. For a separate Mac trial see the [independent board protocol](../Benchmarks/Grid.md).

## Visual response to typed guidance

In the [Photoshop clip](https://openai.com/index/meet-skydive/), a typed request for help with masking leads to a note identifying a toolbar control and a pointing arrow. A second request changes the background to green. The content persists and the arrow takes on the same green color. The recording shows guidance, with no completed mask shown.

| Visible event | First request frame | Elapsed from blur | Recolor frame | Elapsed from blur |
|---|---:|---:|---:|---:|
| Draft text blurs | 207 | 0 ms | 627 | 0 ms |
| Stop control darkens | 214 | 117 ms | 638 | 183 ms |
| Small white or green dot | 268 | 1,017 ms | 687 | 1,000 ms |
| Bubble with first characters | 286 | 1,317 ms | 706 | 1,317 ms |
| Arrow begins | 408 | 3,350 ms | 827 | 3,333 ms |
| Stop control fades, arrow complete | 442 | 3,917 ms | 861 | 3,900 ms |

The [overlay measurement script](../Benchmarks/reference_overlay.py) tracks color changes in fixed screen regions on the 4K/60 fps version. Frame numbers start at zero. Each chosen frame was inspected. Raw timings and digest support reproduction. Blur is an observable proxy, as key-down is invisible. The near-identical two sequences and choreographed transitions make these **illustrative UI timings**. They do not establish model latency or real-world end-to-end response.

## Other embedded material

The [product video](https://openai.com/index/meet-skydive/) and [YouTube trailer](https://www.youtube.com/watch?v=PTuBIC_1tmc) appear to be alternate encodings of the same edit. Both have 3,351 video frames at 24,000/1,001 fps. Sampling every five seconds at 32 × 18 grayscale yielded 28 pairs with mean absolute pixel difference 0.31 on an 8-bit scale. Counting these as two trials would double-count one presentation. See [timecoded demonstrations](Demonstrations.md) for the launch stream and additional cases.

The [Steve and Danny feature](https://openai.com/index/meet-skydive/) is presented as personal testimony. It supplies no official benchmark protocol.

## Reproduce

The scripts require Python 3 and FFmpeg with ffprobe. From the source directory, with authorized research copies in `../Videos/Official` and their numeric IDs in the filenames, run the following.

```sh
python3 Benchmarks/reference_grid.py ../Videos/Official/*1255220650*.mp4
python3 Benchmarks/reference_overlay.py ../Videos/Official/*1254654048*.mp4
```

For a frame-by-frame audit, add `--events` to the grid command. To check the printed score independently, seek to the last tenth of a second of the evaluation clip. The two recordings are 62 s and 15.5 s in this collection. Different video encodings or a future replacement of either source may shift threshold crossings.
