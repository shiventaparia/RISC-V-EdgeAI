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

## Follow-up · Do cadence and gravity help?

**Training participants only.** After v1.0, a second experiment varied the six range features, keeping all 24 inputs, model dimensions, normalization and INT8 arithmetic. No new test predictions were used. The [experiment](../scripts/stair_features.py) applies each transformation separately to complete windows. Each fit computes normalization using its training folds alone.

- **Lag** replaces each axis range with its mean absolute change over 5, 10, 15, 20 or 25 samples. For lag 5, average the 35 absolute differences between samples five positions apart. At nominal 20 Hz this interval is 250 ms. Irregular timestamps limit its interpretation as a cadence measure.
- **Vertical** estimates a gravity direction from mean acceleration over the window. Project each acceleration sample onto that unit vector. Use the standard deviation, range and mean absolute changes over 1, 5, 10 and 20 samples of that projection. Sustained motion can bias this direction.
- **Magnitude** uses the same six statistics on the length of the acceleration vector. In all variants, the remaining 18 features are unchanged.

Each of eight representations was evaluated at three loss weights (1, 2.5 and 4), three seeds (6050–6052) and the same four validation folds, for 288 fits. The table averages over seeds and folds equally. The score is the same combination of macro F1 and stair F1 used above. These validation figures cannot be compared directly to held-out recall.

| Representation | Weight | Up recall | Down recall | Macro F1 | Stair F1 | Score |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Original ranges | 4 | 32.07% | 53.41% | 0.7093 | 0.2910 | 0.5002 |
| Lag 5 | 2.5 | 27.75% | 51.54% | 0.7214 | 0.3018 | 0.5116 |
| Lag 5 | 4 | 35.29% | 52.88% | 0.7140 | 0.2966 | 0.5053 |
| Vertical | 2.5 | 24.76% | 49.69% | 0.7169 | 0.2825 | 0.4997 |
| Magnitude | 4 | 29.15% | 50.27% | 0.7102 | 0.2739 | 0.4920 |

Vertical at 2.5× led on seed 6050 (0.5295) but fell to 0.4782 and 0.4913 on the other seeds. Lag 5 at 2.5× had the best average score, yet upstairs recall fell in every fold relative to the original 4× candidate. Lag 5 at 4× gained 3.23 percentage points upstairs and lost 0.52 downstairs. Its score fell from 0.5303 to 0.5032 on fold four, which contains 194 of the 390 stair windows. Subject 16 alone contributes 140 of those 390.

**Decision.** Keep the released extractor. None of the tested variants improved both stair recalls over the 4× range model. The small number of participants with stair data limits generalization. New paired stair and walking recordings from more people would help distinguish walking from elevation changes. These alternative features were evaluated in Python only.

Run `python3 scripts/stair_features.py` after the dataset setup below. This writes two separate files under `build/stairs`. See [all 24 comparisons](stair-feature-summary.csv) and [all 288 validation records](stair-feature-folds.csv). The experiment leaves the v1.0 model and test files untouched.

## Reproduce

Follow [the dataset setup](activity.md#reproduce-the-experiment). The first command uses training subjects only. Inspect the choice in `build/stairs/validation.json` before refitting. Preserve the original `build/bandx` directory.

```sh
python3 scripts/stairs.py
python3 scripts/stairs.py --test
python3 scripts/live_imu.py stairs --simulate
vivado -mode batch -source scripts/build_pynq.tcl -tclargs stairs live
```

Icarus checked all 1,248 raw-count windows against the candidate's 24 feature bytes, 16 hidden bytes, six scores and class. The integrated Q48 design returned a result in 2,429–2,464 clocks from the last accepted sample, including that edge. Its output is `build/pynq-stairs-live-q48/har.bit`. See [routed results](upgrades.md). The original v1.0 design took 1,751–1,786 clocks. The pin-level fault test also passed. The v1.0 `build/pynq-stairs-live/har.bit` image met 100 MHz at +0.859 ns setup and +0.082 ns hold, using 2,119 LUTs, 1,341 FFs, six DSPs and 11 BRAM tiles. Follow the same [Pmod B guide](live-imu.md). Live accuracy has not been measured.
