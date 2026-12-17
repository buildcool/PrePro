# Bundled fonts

All fonts in this folder are licensed under the SIL Open Font License 1.1 (see each LICENSE-<family>.txt).
Source: https://github.com/google/fonts (ofl/).

`Montserrat-Regular.ttf` and `Montserrat-Bold.ttf` are static instances (wght 400 and 700) of Google Fonts' variable
`Montserrat[wght].ttf` (OFL, no Reserved Font Name), made with fontTools:

    from fontTools.ttLib import TTFont
    from fontTools.varLib import instancer
    instancer.instantiateVariableFont(TTFont("Montserrat[wght].ttf"), {"wght": 700}, updateFontNames=True).save("Montserrat-Bold.ttf")

The variable file isn't shipped: its default instance is Thin, so libass (0.17) found no "Montserrat" to match a
style's name and drew a fallback font instead (Inter Bold on Linux, whatever the PC had elsewhere). With static files
every OS draws the same Montserrat, and the iPhone app draws it too.
