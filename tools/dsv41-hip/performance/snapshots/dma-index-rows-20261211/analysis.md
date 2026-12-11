# DMA-on index-row measurements

Check-mode and failed windows are excluded from speedup claims.

| Window | Order | Restored | Timing eligible | Errors |
|---|---|---|---|---|
| dma-gain-20261211T014005Z-index-control-AB | AB | True | True |  |
| dma-gain-20261211T015138Z-index-check-AB | AB | True | False |  |
| dma-gain-20261211T020147Z-index-timing-AB | AB | True | True |  |
| dma-gain-20261211T021431Z-index-timing-BA | BA | True | True |  |

| Window/mode | Native profile | Tokens | Measured t/s median [min,max] | TTFT median s [min,max] | Warmup t/s |
|---|---|---:|---|---|---|
| dma-gain-20261211T014005Z-index-control-AB/A | current-production-7c-index-off | 4096 | 1733.689 [1733.689, 1733.689] | 2.364 [2.364, 2.364] | 1398.711 [1398.711, 1398.711] |
| dma-gain-20261211T014005Z-index-control-AB/A | current-production-7c-index-off | 32768 | 1731.899 [1731.899, 1731.899] | 18.924 [18.924, 18.924] | 1739.692 [1739.692, 1739.692] |
| dma-gain-20261211T014005Z-index-control-AB/A | current-production-7c-index-off | 131072 | 1607.665 [1607.665, 1607.665] | 81.543 [81.543, 81.543] | 1696.084 [1696.084, 1696.084] |
| dma-gain-20261211T014005Z-index-control-AB/B | merged-source-01cb-index-off | 4096 | 1687.491 [1687.491, 1687.491] | 2.428 [2.428, 2.428] | 1593.480 [1593.480, 1593.480] |
| dma-gain-20261211T014005Z-index-control-AB/B | merged-source-01cb-index-off | 32768 | 1778.600 [1778.600, 1778.600] | 18.427 [18.427, 18.427] | 1038.774 [1038.774, 1038.774] |
| dma-gain-20261211T014005Z-index-control-AB/B | merged-source-01cb-index-off | 131072 | 1698.044 [1698.044, 1698.044] | 77.204 [77.204, 77.204] | 1249.187 [1249.187, 1249.187] |
| dma-gain-20261211T015138Z-index-check-AB/A | merged-source-01cb-index-off | 131072 | 1691.952 [1691.952, 1691.952] | 77.482 [77.482, 77.482] | 1701.702 [1701.702, 1701.702] |
| dma-gain-20261211T015138Z-index-check-AB/B | merged-source-01cb-index-check | 131072 | 1626.784 [1626.784, 1626.784] | 80.585 [80.585, 80.585] | 1635.647 [1635.647, 1635.647] |
| dma-gain-20261211T020147Z-index-timing-AB/A | merged-source-01cb-index-off | 4096 | 1695.422 [1695.422, 1695.422] | 2.417 [2.417, 2.417] | 1591.696 [1591.696, 1591.696] |
| dma-gain-20261211T020147Z-index-timing-AB/A | merged-source-01cb-index-off | 32768 | 1780.805 [1780.805, 1780.805] | 18.405 [18.405, 18.405] | 1790.746 [1790.746, 1790.746] |
| dma-gain-20261211T020147Z-index-timing-AB/A | merged-source-01cb-index-off | 131072 | 1697.208 [1697.208, 1697.208] | 77.242 [77.242, 77.242] | 1699.738 [1699.738, 1699.738] |
| dma-gain-20261211T020147Z-index-timing-AB/B | merged-source-01cb-index-on | 4096 | 1693.783 [1693.783, 1693.783] | 2.419 [2.419, 2.419] | 1697.090 [1697.090, 1697.090] |
| dma-gain-20261211T020147Z-index-timing-AB/B | merged-source-01cb-index-on | 32768 | 1774.172 [1774.172, 1774.172] | 18.474 [18.474, 18.474] | 1784.424 [1784.424, 1784.424] |
| dma-gain-20261211T020147Z-index-timing-AB/B | merged-source-01cb-index-on | 131072 | 1722.316 [1722.316, 1722.316] | 76.116 [76.116, 76.116] | 1723.301 [1723.301, 1723.301] |
| dma-gain-20261211T021431Z-index-timing-BA/A | merged-source-01cb-index-off | 4096 | 1686.073 [1686.073, 1686.073] | 2.430 [2.430, 2.430] | 1687.613 [1687.613, 1687.613] |
| dma-gain-20261211T021431Z-index-timing-BA/A | merged-source-01cb-index-off | 32768 | 1755.492 [1755.492, 1755.492] | 18.670 [18.670, 18.670] | 1774.995 [1774.995, 1774.995] |
| dma-gain-20261211T021431Z-index-timing-BA/A | merged-source-01cb-index-off | 131072 | 1692.753 [1692.753, 1692.753] | 77.445 [77.445, 77.445] | 1694.005 [1694.005, 1694.005] |
| dma-gain-20261211T021431Z-index-timing-BA/B | merged-source-01cb-index-on | 4096 | 1689.350 [1689.350, 1689.350] | 2.426 [2.426, 2.426] | 1449.223 [1449.223, 1449.223] |
| dma-gain-20261211T021431Z-index-timing-BA/B | merged-source-01cb-index-on | 32768 | 1764.039 [1764.039, 1764.039] | 18.580 [18.580, 18.580] | 1757.936 [1757.936, 1757.936] |
| dma-gain-20261211T021431Z-index-timing-BA/B | merged-source-01cb-index-on | 131072 | 1714.275 [1714.275, 1714.275] | 76.473 [76.473, 76.473] | 1714.654 [1714.654, 1714.654] |

Positive throughput gain means faster; positive TTFT change means slower. CIs cluster by restarted window. See JSON for raw file hashes, numerical/route gates and per-request host resource/error deltas.

- 4096 tokens, current-production-7c-index-off → merged-source-01cb-index-off: throughput -2.665%, TTFT +2.734%; 1 windows, AB/BA balanced=False.
- 32768 tokens, current-production-7c-index-off → merged-source-01cb-index-off: throughput +2.696%, TTFT -2.626%; 1 windows, AB/BA balanced=False.
- 131072 tokens, current-production-7c-index-off → merged-source-01cb-index-off: throughput +5.622%, TTFT -5.322%; 1 windows, AB/BA balanced=False.
- 4096 tokens, merged-source-01cb-index-off → merged-source-01cb-index-on: throughput +0.049%, TTFT -0.051%; 2 windows, AB/BA balanced=True.
- 32768 tokens, merged-source-01cb-index-off → merged-source-01cb-index-on: throughput +0.056%, TTFT -0.056%; 2 windows, AB/BA balanced=True.
- 131072 tokens, merged-source-01cb-index-off → merged-source-01cb-index-on: throughput +1.375%, TTFT -1.356%; 2 windows, AB/BA balanced=True.

- Read-only analysis; no API, device, HCA or lifecycle operations.
- Engine uncached prefill throughput and end-to-end TTFT are distinct metrics.
- Declared filesystem warmups are retained separately; prompt caches must report zero reused tokens.
- Check-mode timing never contributes a speedup comparison. Failed/incomplete windows are retained and excluded.
- Independent restarted windows are statistical clusters; two windows provide weak confidence. Repeats within one process are not independent clusters.
- Resource intervals are interior approximate 1s samples. Port counters, CPU, disk and swap overlap and are not additive critical-path phases.
- GTT, VRAM and host available memory overlap on UMA; do not add them. Whole-NVMe reads are host-wide, not exclusively Engram.
- No subtraction or combination of historical original-to-7c percentages with new merged-source measurements.
