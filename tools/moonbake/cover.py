"""Deck-flyer cover score of a bake (docs/07 s9.5 "Deck-cover score", R0 A-187.3).

Sample the equatorial band |lat| <= BAND_LAT_DEG of one 45 degree wedge on a COVER_STEP_DEG grid. At each sample
look along 8 bearings (every 45 degrees) at 150, 300 and 450 m: the bearing is covered when the terrain there is at
least COVER_RISE_M above the sample (a ship flying the deck is hidden behind it from that direction). The score is
the mean covered fraction over all samples and bearings, 0..1. Higher means more hiding places along the deck.
"""

from __future__ import annotations

import numpy as np

from . import sphere
from .bake import Bake
from .preview import sample_all

BAND_LAT_DEG = 45.0
COVER_STEP_DEG = 1.5
COVER_RISE_M = 40.0   # lock_break_agl_m (02 s4)
COVER_BEARINGS = 8
COVER_DISTANCES_M = (150.0, 300.0, 450.0)
WEDGE_LON_DEG = (22.5, 67.5)


def _offset(p: np.ndarray, bearing_deg: float, dist_m: float) -> np.ndarray:
    """Vectorised sphere.offset_point for points p (N, 3): the great-circle step of dist_m along a bearing."""
    east = np.cross(sphere.Z_AXIS, p)
    east /= np.linalg.norm(east, axis=1, keepdims=True)
    north = np.cross(p, east)
    b = np.radians(bearing_deg)
    tang = np.cos(b) * north + np.sin(b) * east
    th = dist_m / sphere.PLANET_RADIUS
    out = np.cos(th) * p + np.sin(th) * tang
    return out / np.linalg.norm(out, axis=1, keepdims=True)


def deck_cover(b: Bake) -> float:
    lat = np.arange(-BAND_LAT_DEG, BAND_LAT_DEG + 1e-9, COVER_STEP_DEG)
    lon = np.arange(WEDGE_LON_DEG[0], WEDGE_LON_DEG[1] + 1e-9, COVER_STEP_DEG)
    la, lo = np.meshgrid(lat, lon)
    p = sphere.from_lat_lon(la.ravel(), lo.ravel())
    h0 = sample_all(b, p)[0]
    covered = np.zeros(len(p))
    for k in range(COVER_BEARINGS):
        hit = np.zeros(len(p), dtype=bool)
        for dist in COVER_DISTANCES_M:
            hit |= sample_all(b, _offset(p, 360.0 * k / COVER_BEARINGS, dist))[0] >= h0 + COVER_RISE_M
        covered += hit
    return float(covered.mean() / COVER_BEARINGS)
