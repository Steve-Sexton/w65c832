# tangnano20k/rtl/video

HDMI text output, 1280 x 720 at 60 Hz. Most of the code comes from the TangNano9K project (see `LICENSE`).
Used by the designs `monitor` and `hdmitest`.

[Up](../README.md)

| File | What it is |
|---|---|
| [`README.md`](README.md) | This index |
| [`video_clocks.v`](video_clocks.v) | PLL from 27 MHz to the 324 MHz serial clock and the 64.8 MHz pixel clock |
| [`video_timing.v`](video_timing.v) | Raster and sync signals |
| [`text_core.v`](text_core.v) | Text picture: 80 x 30 characters, 2 pages, 16 colors. Has the font ROM |
| [`tmds_encoder.v`](tmds_encoder.v) | DVI TMDS encoder of one channel |
| [`hdmi_phy.v`](hdmi_phy.v) | Serializers and LVDS output pins |
| [`vid_dpram.v`](vid_dpram.v) | Dual port block RAM in 8 bit wide parts, for a block RAM fault of this chip |
| [`font_0.hex`](font_0.hex) | Font data, part 1 of 8 (12 x 24 dots, code page 437). See `FONT-LICENSE.txt` |
| [`font_1.hex`](font_1.hex) | Font data, part 2 of 8 |
| [`font_2.hex`](font_2.hex) | Font data, part 3 of 8 |
| [`font_3.hex`](font_3.hex) | Font data, part 4 of 8 |
| [`font_4.hex`](font_4.hex) | Font data, part 5 of 8 |
| [`font_5.hex`](font_5.hex) | Font data, part 6 of 8 |
| [`font_6.hex`](font_6.hex) | Font data, part 7 of 8 |
| [`font_7.hex`](font_7.hex) | Font data, part 8 of 8 |
| [`FONT-LICENSE.txt`](FONT-LICENSE.txt) | Format of the font files and their license (SIL OFL 1.1, Terminus Font) |
| [`LICENSE`](LICENSE) | MIT license of the video files (not of the font) |
