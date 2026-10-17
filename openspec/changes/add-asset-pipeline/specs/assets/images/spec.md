# Spec Delta

## Purpose

Defines the image format used for interface graphics, icons and other 2D assets, and the converter from other image formats.

## ADDED Requirements

### Requirement: Image format
Image sources SHALL be PNG files in 8-bit RGB or RGBA, uploaded to Roblox as image assets and referenced by the game only through the asset ids recorded in the asset manifest.

#### Scenario: Non-PNG image in assets
- **WHEN** the asset directory contains a `.bmp` image
- **THEN** the asset build fails and names the file

### Requirement: Image converter
The tools SHALL convert BMP, TGA and JPEG images to PNG, keeping their size and pixels (transparency included where the source has it).

#### Scenario: Convert BMP
- **WHEN** a 64 × 64 BMP is converted
- **THEN** the result is a 64 × 64 PNG with identical pixels
