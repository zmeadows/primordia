# Scientific palette sources

The tables retain the upstream sRGB decimal values, sample counts and order.
Primordia evaluates the palettes in FP32 after decoding the samples to linear light.

- **bids** — [BIDS/colormap at bc54947](https://github.com/BIDS/colormap/tree/bc549477db0c12b54a5928087552ad2cf274980f),
  `colormaps.py` and `fake_parula.py`. Nathaniel J. Smith and Stéfan van der Walt,
  with Eric Firing for Viridis. [CC0 1.0](CC0-1.0.txt).
- **crameri** — Fabio Crameri, [Scientific colour maps 9.0.0](https://doi.org/10.5281/zenodo.24343380),
  `ScientificColourMaps9.zip`, the original non-cyclic palettes' root RGB tables
  and accompanying classifications. [MIT](CRAMERI-LICENSE.txt).
- **cmocean** — Kristen M. Thyng and contributors, [cmocean v4.0.3](https://github.com/matplotlib/cmocean/tree/v4.0.3),
  the non-cyclic base `*-rgb.txt` tables. See [True Colors of Oceanography](https://doi.org/10.5670/oceanog.2016.66)
  and the [palette documentation](https://matplotlib.org/cmocean/). [MIT](CMOCEAN-LICENSE.txt).
