# Improving stair recall without changing the datapath

The baseline often calls stairs walking. The candidate changes only the loss function during training. Feature order, normalization procedure, network dimensions, quantization, firmware and the 40-sample window are unchanged. Both images are available for comparison.

## Model selection

Subjects 17–26 have no stair windows. An initial attempt to use 21–26 for validation left stair recall undefined. Those scores were discarded. The script now rejects any evaluation partition missing a class.

For each candidate, subjects 1–26 are divided into four disjoint folds by subject number modulo four. The first validation set contains 1, 5, 9, 13, 17, 21 and 25. The other sets start at 2, 3 and 4. A subject contributes to either training or validation within a fold. Training fits the feature means and scales from scratch and uses seed 6050. Both stair classes receive the same loss multiplier. Every other example keeps weight one.

The [validation sweep](validation.csv) averages each metric equally across folds. Selection maximizes the mean of six-class macro F1 and the mean of the two stair F1 scores. This balances precision and recall. The winning **4×** weight scored 0.5201 compared to 0.4700 unweighted. The next candidate, 2.5×, scored 0.5177. That small margin and the concentration of stair examples in subject 16 limit confidence in the choice.

The selection code was committed before the new held-out evaluation. The final fit used all 7,710 training windows. Subjects 27–33 were excluded from the sweep and final training. This is the same test cohort used to diagnose the original weakness, so a new recording cohort is still needed for independent validation.

## Held-out INT8 results

| Metric | Original | 4× stair weight |
| --- | ---: | ---: |
| Upstairs recall | 24/85 (28.24%) | 31/85 (36.47%) |
| Downstairs recall | 16/91 (17.58%) | 26/91 (28.57%) |
| Walking recall | 300/359 (83.57%) | 276/359 (76.88%) |
| Macro F1 | 0.6612 | 0.6783 |
| Accuracy | 976/1,248 (78.21%) | 966/1,248 (77.40%) |

The gain is 17 additional correct stair classifications. The cost includes 24 fewer correct walking classifications. The original model remains the default. Use the separate candidate when stair recall matters more. Neither model reliably recognizes stairs.

Rows are actual classes, columns are predictions.

| True class | Walk | Jog | Type | Write | Up | Down |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Walk | 276 | 5 | 2 | 1 | 19 | 56 |
| Jog | 3 | 214 | 0 | 0 | 0 | 12 |
| Type | 0 | 1 | 152 | 57 | 0 | 0 |
| Write | 0 | 2 | 5 | 267 | 0 | 0 |
| Up | 40 | 6 | 1 | 0 | 31 | 7 |
| Down | 29 | 10 | 5 | 2 | 19 | 26 |

## Reproduce

Follow [the dataset setup](activity.md#reproduce-the-experiment). The first command uses training subjects only. Inspect the choice in `build/stairs/validation.json` before refitting. Preserve the original `build/bandx` directory.

```sh
python3 scripts/stairs.py
python3 scripts/stairs.py --test
python3 scripts/live_imu.py stairs --simulate
vivado -mode batch -source scripts/build_pynq.tcl -tclargs stairs live
```

Icarus checked all 1,248 raw-count windows against the candidate's 24 feature bytes, 16 hidden bytes, six scores and class. The result arrived 1,751–1,786 clocks from the last accepted sample, including that edge. The pin-level fault test also passed. The separate `build/pynq-stairs-live/har.bit` image met 100 MHz at +0.859 ns setup and +0.082 ns hold, using 2,119 LUTs, 1,341 FFs, six DSPs and 11 BRAM tiles. Follow the same [Pmod B guide](live-imu.md). Live accuracy has not been measured.
