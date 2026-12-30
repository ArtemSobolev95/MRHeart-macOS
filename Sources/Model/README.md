# Ventricle model

`ventricles.htnet` holds the weights of **ventricular_short_axis_3label 0.3.2** from the MONAI Model Zoo
(Eric Kerfoot, King's College London), MIT licence (`LICENSE-model.txt`). The authors intend it for research only.
Method: Kerfoot E, et al. *Left-Ventricle Quantification Using Residual U-Net.* STACOM 2018, LNCS 11395.

Changed: converted with `Tools/convert_model.py` (weights stored as 8-bit integers with a scale per channel). On the
model's own example image the result gives the same label as the original in 99.99 % of pixels.
