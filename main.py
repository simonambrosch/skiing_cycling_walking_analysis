import argparse
import math
import re
from pathlib import Path

import numpy as np
import pandas as pd
import matplotlib.pyplot as plt

import gpxpy
from shapely.geometry import LineString, Point, shape
from shapely.strtree import STRtree

# ---------- helpers ----------

# py .\main.py --gpx ".\car\28_Dec_2025_19_09_23.gpx" --roads "C:\osm_at\austria-maxspeed.geojsonseq" --maxdist 50 --outcsv ".\result.csv"

def haversine_m(lat1, lon1, lat2, lon2):
    R = 6371000.0
    phi1 = np.radians(lat1)
    phi2 = np.radians(lat2)
    dphi = np.radians(lat2 - lat1)
    dl = np.radians(lon2 - lon1)
    a = np.sin(dphi / 2.0) ** 2 + np.cos(phi1) * np.cos(phi2) * np.sin(dl / 2.0) ** 2
    return R * (2.0 * np.arctan2(np.sqrt(a), np.sqrt(1.0 - a)))

def parse_maxspeed_kmh(val):
    """
    Convert OSM maxspeed-ish values to numeric km/h where possible.
    Leaves many non-numeric cases as NaN (signals, walk, none, AT:urban, etc.).
    """
    if val is None:
        return np.nan
    s = str(val).strip().lower()
    if not s:
        return np.nan

    # strip common suffix
    s = s.replace("km/h", "").replace("kph", "").strip()

    # ignore non-numeric tokens
    if any(tok in s for tok in ["signals", "variable", "walk", "none", "unposted"]):
        return np.nan

    # country defaults tokens - keep NaN by default
    if s in {"at:urban", "at:rural", "at:motorway", "at:trunk"}:
        return np.nan

    m = re.search(r"(\d+(?:\.\d+)?)", s)
    if not m:
        return np.nan
    x = float(m.group(1))
    return x if x > 0 else np.nan

def iter_geojson_features(path: Path):
    """
    Yields GeoJSON Feature dicts from either:
      - FeatureCollection .geojson/.json
      - GeoJSONSeq .geojsonseq (one feature per line)
    """
    ext = path.suffix.lower()

    if ext == ".geojsonseq":
        with path.open("r", encoding="utf-8", errors="ignore") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                # some files may contain RS (0x1e) record separator; strip it
                if line[0] == "\x1e":
                    line = line[1:].lstrip()
                try:
                    import json
                    yield json.loads(line)
                except Exception:
                    continue
        return

    # normal geojson
    import json
    txt = path.read_text(encoding="utf-8", errors="ignore")
    # strip UTF-8 BOM if present
    if txt and txt[0] == "\ufeff":
        txt = txt[1:]
    obj = json.loads(txt)
    feats = obj.get("features", [])
    for f in feats:
        yield f

def load_roads_with_speed(path: Path):
    """
    Returns:
      lines: list[shapely.LineString]
      speeds: np.ndarray float km/h aligned with lines
    """
    lines = []
    speeds = []

    for feat in iter_geojson_features(path):
        if not isinstance(feat, dict):
            continue
        geom = feat.get("geometry")
        if not geom:
            continue
        gtype = geom.get("type", "")
        coords = geom.get("coordinates")

        props = feat.get("properties") or {}
        # osmium export sometimes nests tags
        tags = props.get("tags") if isinstance(props.get("tags"), dict) else {}
        ms_raw = props.get("maxspeed", None)
        if ms_raw is None and isinstance(tags, dict):
            ms_raw = tags.get("maxspeed", None)

        sp = parse_maxspeed_kmh(ms_raw)
        if not np.isfinite(sp):
            continue

        try:
            if gtype == "LineString" and coords:
                # coords are [lon, lat]
                lines.append(LineString([(c[0], c[1]) for c in coords]))
                speeds.append(sp)
            elif gtype == "MultiLineString" and coords:
                for part in coords:
                    if part and len(part) >= 2:
                        lines.append(LineString([(c[0], c[1]) for c in part]))
                        speeds.append(sp)
        except Exception:
            continue

    if not lines:
        raise RuntimeError("No LineStrings with numeric maxspeed found in the roads file.")
    return lines, np.array(speeds, dtype=float)

def read_gpx_points(path: Path):
    """
    Returns DataFrame with columns: time (datetime64[ns, UTC]), lat, lon
    """
    with path.open("r", encoding="utf-8", errors="ignore") as f:
        gpx = gpxpy.parse(f)

    rows = []
    for track in gpx.tracks:
        for seg in track.segments:
            for p in seg.points:
                if p.time is None:
                    continue
                rows.append((pd.to_datetime(p.time, utc=True), p.latitude, p.longitude))

    if not rows:
        raise RuntimeError("No GPX track points with timestamps found.")
    df = pd.DataFrame(rows, columns=["time", "lat", "lon"]).dropna()
    df = df.sort_values("time").drop_duplicates("time").reset_index(drop=True)
    return df

def compute_speed_kmh(df: pd.DataFrame):
    lat = df["lat"].to_numpy()
    lon = df["lon"].to_numpy()
    t = df["time"].to_numpy()

    d = haversine_m(lat[:-1], lon[:-1], lat[1:], lon[1:])
    dt = (t[1:] - t[:-1]) / np.timedelta64(1, "s")
    v = np.full(len(df), np.nan, dtype=float)
    good = dt > 0
    v[1:][good] = (d[good] / dt[good]) * 3.6
    return v

def approx_deg_buffer_for_meters(lat_deg, meters):
    """
    Rough conversion meters -> degrees for a buffer box query.
    Good enough for candidate search.
    """
    deg_lat = meters / 111_320.0
    deg_lon = meters / (111_320.0 * max(0.2, math.cos(math.radians(lat_deg))))
    return max(deg_lat, deg_lon)

# ---------- main matching ----------

def match_speed_limits(points_lonlat, lines, speeds_kmh, max_dist_m=30.0):
    """
    For each point: find nearest line and return its speed if within max_dist_m.
    Uses STRtree for fast spatial lookup.
    """
    tree = STRtree(lines)
    # Shapely STRtree returns geometries; we map geometry id -> index
    geom_to_idx = {id(g): i for i, g in enumerate(lines)}

    out_speed = np.full(len(points_lonlat), np.nan, dtype=float)
    out_dist_m = np.full(len(points_lonlat), np.nan, dtype=float)

    for i, (lon, lat) in enumerate(points_lonlat):
        p = Point(lon, lat)

        # query by a bbox buffer in degrees to reduce candidates
        deg_buf = approx_deg_buffer_for_meters(lat, max_dist_m * 2.0)
        candidates = tree.query(p.buffer(deg_buf))

        if not candidates:
            continue

        best_d = float("inf")
        best_s = np.nan

        # distances are in degrees; convert to meters roughly using local scale
        m_per_deg_lat = 111_320.0
        m_per_deg_lon = 111_320.0 * math.cos(math.radians(lat))

        for g in candidates:
            d_deg = p.distance(g)  # in degrees
            # rough meters using worst-case scale
            d_m = d_deg * min(m_per_deg_lat, max(1.0, m_per_deg_lon))
            if d_m < best_d:
                best_d = d_m
                best_s = speeds_kmh[geom_to_idx[id(g)]]

        if best_d <= max_dist_m:
            out_speed[i] = best_s
            out_dist_m[i] = best_d

    return out_speed, out_dist_m

# ---------- script ----------

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--gpx", required=True, help="Input GPX track file")
    ap.add_argument("--roads", required=True, help="Roads GeoJSON or GeoJSONSeq with maxspeed")
    ap.add_argument("--maxdist", type=float, default=30.0, help="Max match distance in meters (default 30)")
    ap.add_argument("--smooth", type=int, default=5, help="Rolling median window in samples for speed smoothing")
    ap.add_argument("--outcsv", default="", help="Optional output CSV path")
    args = ap.parse_args()

    gpx_path = Path(args.gpx)
    roads_path = Path(args.roads)

    print("Reading GPX...")
    df = read_gpx_points(gpx_path)
    df["speed_kmh"] = compute_speed_kmh(df)
    df["speed_kmh_smooth"] = df["speed_kmh"].rolling(args.smooth, center=True, min_periods=1).median()

    print("Loading roads with maxspeed...")
    lines, speeds = load_roads_with_speed(roads_path)
    print(f"Road line parts with numeric maxspeed: {len(lines):,}")

    print("Matching speed limits (nearest road)...")
    pts = list(zip(df["lon"].to_numpy(), df["lat"].to_numpy()))
    df["speedlimit_kmh"], df["match_dist_m"] = match_speed_limits(pts, lines, speeds, max_dist_m=args.maxdist)

    df["overspeed_kmh"] = df["speed_kmh_smooth"] - df["speedlimit_kmh"]
    df["overspeed_flag"] = df["overspeed_kmh"] > 0.1

    valid = df["speedlimit_kmh"].notna() & df["speed_kmh_smooth"].notna()
    if valid.any():
        pct = 100.0 * df.loc[valid, "overspeed_flag"].mean()
        mx = df.loc[valid, "overspeed_kmh"].max()
        print(f"Matched points: {valid.sum():,}/{len(df):,} ({100*valid.mean():.1f}%)")
        print(f"Overspeed points: {pct:.1f}%")
        print(f"Max overspeed: {mx:.1f} km/h")
    else:
        print("No matched speed limits. Try increasing --maxdist or check roads file.")

    if args.outcsv:
        df.to_csv(args.outcsv, index=False)
        print(f"Wrote {args.outcsv}")

    # ---- plots ----
    plt.figure()
    plt.plot(df["time"], df["speed_kmh_smooth"], label="Vehicle speed (km/h)")
    plt.plot(df["time"], df["speedlimit_kmh"], label="Speed limit (km/h)")
    plt.grid(True)
    plt.legend()
    plt.xlabel("Time")
    plt.ylabel("Speed (km/h)")
    plt.title("Speed vs Speed Limit (nearest OSM road)")

    plt.figure()
    plt.plot(df["time"], df["overspeed_kmh"], label="Overspeed (km/h)")
    plt.axhline(0, linestyle="--")
    plt.grid(True)
    plt.legend()
    plt.xlabel("Time")
    plt.ylabel("km/h")
    plt.title("Overspeed = speed - limit")

    plt.figure()
    plt.plot(df["lon"], df["lat"], "-", label="Track")
    ov = df["overspeed_flag"].fillna(False).to_numpy()
    plt.plot(df["lon"].to_numpy()[ov], df["lat"].to_numpy()[ov], ".", label="Overspeed")
    plt.axis("equal")
    plt.grid(True)
    plt.xlabel("Longitude")
    plt.ylabel("Latitude")
    plt.title("Track + overspeed points")
    plt.legend()

    plt.show()


if __name__ == "__main__":
    main()
