# Activity recognition with signed DOT4

This page describes the original model and firmware. The [inference measurements](inference.md) use the same weights, preprocessing, split and output semantics with an optional faster instruction schedule.

The demo classifies a prerecorded motion window. Python converts samples to 24 signed bytes. RV32 machine code computes both dense layers, clips the hidden activations, writes all six scores and selects the first maximum. No host code computes the answer for the CPU. The testbench compares the CPU's stores to a separate Python reference.

## Reproduce the experiment

Use Python 3 with NumPy. The measured run used Python 3.14.6 and NumPy 2.5.4 on Windows. Icarus 11.0 ran the RTL in WSL. Download [BandX-Activity v1.0](https://zenodo.org/records/14543551) as `build/har/BandX-Activity.zip`. The training script checks the archive against the published MD5. It reads only the 33 raw motion CSV files, ignoring the demographics, notebooks and pre-windowed split. Keep the archive, trained weights, recordings and test images in the ignored build directory.

```sh
python3 scripts/train_har.py build/har/BandX-Activity.zip
python3 scripts/regress.py --full-bandx
```

The two commands can run from different environments sharing the checkout. The regression alone needs only Python's standard library and Icarus. Use `--bandx` for a shorter recorded-data check. CI runs with a separate seeded synthetic model and vectors so that no dataset download is needed.

## Data and model

The [BandX release](https://doi.org/10.5281/zenodo.14543551) uses an MPU6050 on the wrist, sampled at a nominal 20 Hz. Subjects 1–26 supply training data and 27–33 form the held-out set. This split precedes feature extraction. Cycling occurs only for subject 16, so this experiment excludes it. Some participants lack other activities too.

Within each subject, normalize timestamps to milliseconds. Start a new sequence on a label change, a non-increasing timestamp or a gap over 200 ms. Use non-overlapping windows of 40 consecutive readings, dropping incomplete tails. Intervals vary, so these windows are approximately two seconds. For each of the six axes in CSV order compute the mean, population standard deviation, range and mean absolute first difference. Concatenate in that statistic order. Standardize each feature using training data alone.

The network uses a 24-input dense layer, 16 ReLU units and six linear outputs. Training uses a fixed seed of 6050 and 40 epochs of Adam with batches of up to 128. The output class follows the table order below. Post-training quantization rounds and clips normalized inputs at scale 32 and weights at scale 64 to signed INT8. Biases use signed INT32 at scales 2048 and 1024. Shift the first accumulator right by seven bits and clamp to [0,127]. This gives hidden activations at scale 16. The output layer compares INT32 logits directly.

## Measured results

The training partition produced 7,710 windows. On 1,248 held-out windows the floating model classified 974 correctly (78.04%). The integer reference classified 976 correctly (78.21%) with macro F1 of 0.661. A two-window difference on one split is too small to infer that quantization improves accuracy.

Rows are true labels and columns are integer predictions. The biggest weakness is confusion between stairs and level walking. Only 24 of 85 upstairs and 16 of 91 downstairs windows were classified correctly.

| True class | Walk | Jog | Type | Write | Up | Down |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 0 Walking | 300 | 10 | 2 | 2 | 7 | 38 |
| 1 Jogging | 9 | 216 | 1 | 0 | 0 | 3 |
| 2 Typing | 1 | 0 | 153 | 56 | 0 | 0 |
| 3 Writing | 0 | 2 | 5 | 267 | 0 | 0 |
| 4 Upstairs | 50 | 8 | 1 | 1 | 24 | 1 |
| 5 Downstairs | 33 | 16 | 7 | 3 | 16 | 16 |

The five-stage RTL matched all 16 hidden bytes, six scores and the predicted class for every held-out window. The two-state DSP core with counters and the five-stage core also passed the shorter test using the first two windows of each true class. Reference agreement verifies implementation. It includes misclassified windows.

## Firmware and memory

[The image generator](../scripts/har_image.py) emits 70 instructions with 636 bytes of initialized data including the output buffers. Each inference executes 120 DOT4 instructions (16 × 6 plus 6 × 4). The replay image uses the first selected input. The program uses only the RV32 subset and custom DOT4. No cross compiler is required.

| Byte address | Contents |
| --- | --- |
| 0–23 | Six little-endian packed input words |
| 24–39 | Hidden bytes written by SB |
| 40–63 | Six INT32 logits |
| 64–67 | Winning class |
| 68–635 | Hidden then output neurons, each with a bias followed by packed weights |

The model file `build/bandx/model.npz` contains the training normalization constants, quantized weights, biases and class order. Prediction quality on a different sensor, sampling schedule or body position remains unmeasured. Live use requires acquisition, unit and orientation calibration, feature extraction and a host input path. The current build replays a fixed input.

## Attribution

Bidyut Saha and Riya Samanta, [BandX-Activity v1.0](https://zenodo.org/records/14543551), Zenodo, 2024, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). This project creates its own participant split, features, quantization and model. The release cites these related works.

- Saha, Samanta, Ghosh and Roy, *BandX: An intelligent IoT-band for human activity recognition based on TinyML*, ICDCN 2023.
- Saha, Samanta, Ghosh and Roy, *TinyML-Driven On-Device Personalized Human Activity Recognition and Auto-Deployment to Smart Bands*, AI-ML Systems 2023.
- Saha, Samanta, Roy, Chakraborty and Ghosh, *Personalized Human Activity Recognition: Real-time On-device Training and Inference*, IEEE Consumer Electronics Magazine, 2024.
