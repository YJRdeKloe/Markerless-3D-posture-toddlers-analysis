# Markerless 3D posture estimation in toddler home recordings

**Reproducibility package for Behavior Research Methods submission**

---

## Reproducibility Statement

This repository provides all data and code necessary to reproduce the analyses reported in the manuscript.

Due to privacy restrictions, raw video recordings cannot be shared. Instead, we provide:

* anonymized 3D keypoint data
* derived Spatial Information (SI) values
* complete analysis pipelines

---

## Overview

This repository accompanies the manuscript:

*Markerless 3D posture estimation from toddler home recordings: evaluation of spatial accuracy and geometrical consistency*

The repository includes three main analysis pipelines:

1. Spatial accuracy analysis
2. Geometrical consistency analysis
3. Spatial Information (SI) and accuracy analysis

---

## Data availability

The original data consist of video recordings of toddlers and are not publicly available due to privacy and ethical considerations.

To ensure reproducibility, we provide:

* 3D keypoint data (`.csv`)
* Derived Spatial Information values (`SI_table.csv`)
* All analysis scripts

This allows full reproduction of all reported results without access to the raw videos.

---

## Folder structure

```
Codes/
├── Accuracy/
│   └── run_accuracy.m
├── Geometrical Consistency/
│   └── run_geometrical_consistency.m
├── SpatialInfo_Accuracy/
│   ├── run_SI_accuracy.m
│   ├── compute_SI_frameset.m
│   └── Sobel_gradient_main.m

Data/
├── Accuracy/
│   ├── With Pretrain/
│   │   └── Model_1 ... Model_5
│   └── Without Pretrain/
│       └── Model_1 ... Model_5
├── Geometrical Consistency/
│   └── (per child, per configuration)
└── SpatialInformation/
    ├── SI_table.csv
    └── SI_table.mat

Output/
├── Accuracy/
├── Geometrical Consistency/
└── SpatialInfo_Accuracy/
```

---

## Requirements

* MATLAB (tested with R2020b or later)
* Statistics and Machine Learning Toolbox (for `fitlme`)

---

## How to reproduce the analyses

Run all scripts from a clean MATLAB session.

---

### 1. Spatial accuracy

```
cd Codes/Accuracy
run_accuracy
```

This will:

* compute Euclidean keypoint error
* generate summary tables
* fit the linear mixed-effects model
* reproduce the main accuracy results

---

### 2. Geometrical consistency

```
cd Codes/Geometrical Consistency
run_geometrical_consistency
```

This will:

* compute segment lengths
* compute RMS-s2s (temporal variability)
* generate figures and summary tables

---

### 3. Spatial Information (SI) and accuracy

```
cd Codes/SpatialInfo_Accuracy
run_SI_accuracy
```

This will:

* load `SI_table.csv`
* merge SI with accuracy data
* fit the model:

```
distance_mm ~ SI + nkp + (1 | child) + (1 | frame) + (1 | keypoint)
```

---

## Spatial Information (SI)

SI values are computed from video frames using Sobel gradients.

Because videos cannot be shared, we provide:

```
Data/SpatialInformation/SI_table.csv
```

This file contains:

* child
* frame
* sample_idx
* SI

All SI-based analyses use this table directly.

---

## Notes on reproducibility

* All scripts use relative paths
* All results are written to the `Output/` folder
* Model inference is deterministic (evaluation mode)
* Outlier removal uses a 1.5 × IQR rule

---

## Contact

For questions, please contact:
[yentl.dekloe@donders.ru.nl](mailto:yentl.dekloe@donders.ru.nl)

---

## License

This repository is provided for academic reproducibility purposes.
