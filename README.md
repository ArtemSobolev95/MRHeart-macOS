# MR Heart for IsiX and Horos (macOS)

Ventricular volumes, ejection fraction and LV mass from a short-axis cine: automatic contours on all slices and phases,
quick correction, comparison with normal values for adults and children, and a report in Russian or English.

**Research and reading aid, not a certified medical device. Check every contour, number and sentence.**

## Download

Current version: **1.0**. Click the package for your viewer:

| Viewer | Download | macOS | Mac |
|---|---|---|---|
| IsiX DICOM Viewer 6+ (GitHub build) | [**MRHeartReport-IsiX-1.0.zip**](https://github.com/ArtemSobolev95/MRHeart-macOS/raw/main/downloads/MRHeartReport-IsiX-1.0.zip) | 15 or later | Apple silicon and Intel |
| Horos 3.3/4.0 (untested) | [**MRHeartReport-Horos-1.0.zip**](https://github.com/ArtemSobolev95/MRHeart-macOS/raw/main/downloads/MRHeartReport-Horos-1.0.zip) | 11 or later | Apple silicon and Intel |

The App Store version of IsiX loads no plugins; use the
[GitHub build of IsiX](https://github.com/ThalesMMS/IsiX-DICOM-Viewer-macOS/releases).

## Install

1. Quit the viewer.
2. Unzip the package and double-click **Install MR Heart.command**. If macOS blocks it: System Settings ›
   Privacy & Security › *Open Anyway*, then double-click it again.
3. Open the viewer.

From the source: double-click **Build and install for IsiX.command** (needs Xcode or its command line tools).
`TARGET=horos ./build.sh install` builds for Horos (untested).

The network is part of the plugin and runs on the Mac. Nothing is sent anywhere.

Then *Plugins › ROI Tools › MR Heart*, or its toolbar button.

## Use

1. **Contours.** Open the short-axis cine and start the plugin. *Segment Heart* outlines the LV cavity (red), the wall
   (green) and the RV cavity (yellow) on every image, and finds end diastole and end systole from the LV volume curve.
   **All Slices** shows both phases of every slice at once. Click *LV* or *RV* on a slice to count it or not; click a
   slice to open it in the viewer and correct it with the brushes. If each slice is a series of its own, select them all
   and open them in one window.
2. **Results.** Age, sex, height, weight and heart rate come from the DICOM files where they are given.
3. **Report.** On *17 Segments*, click to mark wall motion and late enhancement. *Copy Report* puts the text on the
   clipboard; *Save PDF to Study* adds pages with the table, volume curve, segments, text and contours as a series.
   An earlier study of the same patient (same ID and name) read with the plugin is compared automatically.

Orange notes point out contradictions: LV and RV stroke volumes that differ, LV mass that differs between diastole and
systole, low temporal resolution.

## Normal values

| Who | Source | Range |
|---|---|---|
| Adults | SCMR reference values, 2025 update, tables 3, 9, 45 | by sex, as printed |
| Children from 140 cm | the same, tables 24-32 (Voges 2023, 154 children) | 5th-95th centile by height |
| Smaller children | Valsangiacomo Buechel 2009 (50 children, 7 months-18 years) | ± 2 SD by BSA |

Children also get a z-score by BSA (Buechel). The set can be chosen by hand. BSA: Mosteller. Papillary muscles and
trabeculae count as cavity, not as mass, in the contours and in all these sources. The adult ranges are not split by age.
The Buechel paper prints its SDs without saying that they are of log10; that reading is an inference, supported by its
agreement with the centiles by height.

## How well the contours work

The network is MONAI's `ventricular_short_axis_3label` (King's College London). **It has not been validated here against
expert contours.** It was looked at on three sample patients from public datasets: good in the middle of the heart, less
reliable for the RV and at the base, where the plugin ends the LV once less than half of the cavity is surrounded by
myocardium. Before relying on it, compare some of your own patients with your usual software.

## Files the plugin writes

`~/Library/Application Support/MR Heart/Reports/`: results, text and contours of each study, with patient ID and name,
readable only by your user account.

## Build and test

```sh
./build.sh install                   # IsiX
TARGET=isix ./package.sh             # zip in dist/
Tests/run.sh                         # core, normal values, report text
```

## Credits and licence

Plugin: BSD 3-Clause. Model: Eric Kerfoot, KCL, MIT. Inspired by Konrad Werys's MRHeart. See `NOTICE`.
