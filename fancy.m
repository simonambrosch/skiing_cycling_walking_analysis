%% gpx_speed_vs_speedlimit.m
% Full script:
%  - Reads a GPX track (your driven path)
%  - Computes vehicle speed from GPS + timestamps
%  - Loads an OSM-derived roads file (GeoJSON) that includes maxspeed tags
%  - For each GPS point, finds the nearest road segment (approx. robust)
%  - Plots your speed vs speed limit over time + a map overlay
%
% IMPORTANT:
% 1) You need a roads dataset that has speed limits per road feature.
%    Best: create it from OSM (Geofabrik Austria PBF) with osmium export to GeoJSON.
%    If you used geojsonseq output, convert it to GeoJSON first:
%       ogr2ogr -f GeoJSON austria-maxspeed.geojson austria-maxspeed.geojsonseq
%
% 2) This script is written to work with Mapping Toolbox if available.
%    It also uses Statistics Toolbox for knnsearch if available (faster). Without it,
%    it falls back to a slower brute-force nearest search.

clear; close all; clc;

%% ---- User inputs (file pickers) ----
[gpxName, gpxPath] = uigetfile({'*.gpx','GPX files (*.gpx)'}, 'Select GPX file');
if isequal(gpxName,0), error('No GPX selected.'); end
gpxFile = fullfile(gpxPath, gpxName);

% Your roads file (GeoJSON) containing maxspeed
% (Output of osmium export -f geojson or converted from geojsonseq)
[geoName, geoPath] = uigetfile({'*.geojson;*.json','GeoJSON (*.geojson, *.json)'}, 'Select roads GeoJSON with maxspeed');
if isequal(geoName,0), error('No GeoJSON selected.'); end
roadsFile = fullfile(geoPath, geoName);

%% ---- Read GPX track: lat/lon/time ----
[lat, lon, t] = read_gpx_track(gpxFile);

% Clean and ensure column vectors
lat = lat(:); lon = lon(:); t = t(:);
good = isfinite(lat) & isfinite(lon) & ~isnat(t);
lat = lat(good); lon = lon(good); t = t(good);

if numel(lat) < 5
    error('GPX track too short or missing timestamps.');
end

% Ensure time is strictly increasing (GPX can contain duplicates)
[ t, uniqIdx ] = unique(t, 'stable');
lat = lat(uniqIdx);
lon = lon(uniqIdx);

%% ---- Compute speed from GPS (m/s and km/h) ----
% Great-circle distances between consecutive points
d_m = haversine_m(lat(1:end-1), lon(1:end-1), lat(2:end), lon(2:end));

dt_s = seconds(diff(t));
badDt = dt_s <= 0 | ~isfinite(dt_s);
dt_s(badDt) = NaN;

v_mps = d_m ./ dt_s;
v_kmh = v_mps * 3.6;

% Align to same length as samples: put speed at sample i (2..end), NaN at first
v_kmh = [NaN; v_kmh(:)];

% Optional: mild smoothing (helps noisy 1 Hz GPS)
% You can tune window size depending on your sampling rate.
win = 5; % samples
v_kmh_smooth = movmedian(v_kmh, win, 'omitnan');

%% ---- Load roads + maxspeed and build segment index ----
fprintf('Loading roads from: %s\n', roadsFile);
roads = read_roads_geojson(roadsFile);

% Build segments from LineStrings (each segment inherits the feature's speed limit)
[seg, stats] = build_segments_from_roads(roads);

fprintf('Road features loaded: %d\n', stats.nFeatures);
fprintf('Segments built:        %d\n', stats.nSegments);
fprintf('Segments with speed:   %d\n', stats.nSegmentsWithSpeed);

if stats.nSegmentsWithSpeed < 1000
    warning('Very few segments with speed limits. Your GeoJSON might be filtered too much or maxspeed missing.');
end

%% ---- Assign speed limit to each GPS point (nearest segment) ----
% For performance: first candidate selection by KD-tree on segment midpoints,
% then exact point-to-segment distance on only K candidates.
K = 12; % candidates per GPS point (increase for higher accuracy, slower)

fprintf('Assigning nearest speed limit for %d GPS points...\n', numel(lat));
[speedLimit_kmh, nearestDist_m] = match_speedlimits(lat, lon, seg, K);

%% ---- Some cleanup / interpretation ----
% speedLimit_kmh may be NaN where no nearby road segment had a usable speed
% Filter out crazy matches: e.g., if nearest road is too far away, ignore
maxAcceptDist_m = 30; % adjust (urban can be tighter, rural can be looser)
speedLimit_kmh(nearestDist_m > maxAcceptDist_m) = NaN;

overspeed = v_kmh_smooth - speedLimit_kmh;
overspeedFlag = overspeed > 0.1; % >0.1 km/h, basically any overspeed

%% ---- Plots ----

% 1) Time series: vehicle speed vs speed limit
figure('Name','Speed vs Speed Limit','Color','w');
plot(t, v_kmh_smooth, 'LineWidth', 1.2); hold on;
plot(t, speedLimit_kmh, 'LineWidth', 1.2);
grid on;
xlabel('Time');
ylabel('Speed (km/h)');
legend('Vehicle speed (smoothed)','Speed limit (nearest road)','Location','best');
title('Speed vs Speed Limit (nearest road segment)');
ylim([0, max([v_kmh_smooth; speedLimit_kmh], [], 'omitnan') * 1.1]);

% 2) Overspeed plot
figure('Name','Overspeed','Color','w');
plot(t, overspeed, 'LineWidth', 1.2);
yline(0, '--');
grid on;
xlabel('Time');
ylabel('Overspeed (km/h)');
title('Overspeed = Vehicle speed - Speed limit');

% 3) Map overlay: colored points where overspeed happens
figure('Name','Map','Color','w');
try
    geoplot(lat, lon, '-', 'LineWidth', 1.0); hold on;
    % Mark overspeed points
    geoplot(lat(overspeedFlag), lon(overspeedFlag), '.', 'MarkerSize', 10);
    title('Track (line) and Overspeed points (dots)');
    geobasemap streets;
    legend('Track','Overspeed','Location','best');
catch
    % If geoplot unavailable
    plot(lon, lat, '-'); hold on;
    plot(lon(overspeedFlag), lat(overspeedFlag), '.');
    axis equal; grid on;
    xlabel('Lon'); ylabel('Lat');
    title('Track and Overspeed points (fallback plot)');
end

% 4) Summary stats
valid = isfinite(speedLimit_kmh) & isfinite(v_kmh_smooth);
if any(valid)
    pctOver = 100 * mean(overspeedFlag(valid));
    maxOver = max(overspeed(valid), [], 'omitnan');
    fprintf('\nSummary (only points with matched speed limit):\n');
    fprintf('  matched points: %d / %d (%.1f%%)\n', nnz(valid), numel(valid), 100*nnz(valid)/numel(valid));
    fprintf('  overspeed points: %.1f%%\n', pctOver);
    fprintf('  max overspeed: %.1f km/h\n', maxOver);
else
    fprintf('\nNo valid matched speed limits (everything NaN). Check your roads dataset and/or maxAcceptDist_m.\n');
end

%% ======================= Local functions =======================

function [lat, lon, t] = read_gpx_track(gpxFile)
% Reads the first track segment from a GPX file.
% Prefers Mapping Toolbox gpxread if available; otherwise uses xml parsing.

    if exist('gpxread','file') == 2
        % Mapping Toolbox
        S = gpxread(gpxFile);
        % S can contain multiple tracks/segments; try to pick the biggest
        if isstruct(S) && isfield(S,'Latitude') && isfield(S,'Longitude')
            lat = S.Latitude;
            lon = S.Longitude;
            if isfield(S,'Time')
                t = S.Time;
            else
                error('GPX has no Time field; need timestamps to compute speed.');
            end
            return;
        end
    end

    % Fallback: basic XML parse for <trkpt lat=".." lon=".."><time>...</time>
    doc = xmlread(gpxFile);
    trkpts = doc.getElementsByTagName('trkpt');
    n = trkpts.getLength();
    if n == 0
        error('No <trkpt> elements found in GPX.');
    end

    lat = nan(n,1);
    lon = nan(n,1);
    t   = NaT(n,1);

    for i = 1:n
        node = trkpts.item(i-1);
        lat(i) = str2double(char(node.getAttribute('lat')));
        lon(i) = str2double(char(node.getAttribute('lon')));

        % Find first <time> child
        kids = node.getElementsByTagName('time');
        if kids.getLength() > 0
            timeStr = char(kids.item(0).getTextContent());
            % GPX time usually ISO 8601 UTC "YYYY-MM-DDTHH:MM:SSZ"
            try
                t(i) = datetime(timeStr, 'InputFormat', 'yyyy-MM-dd''T''HH:mm:ss''Z''');
            catch
                % ISO 8601 with milliseconds
                t(i) = datetime(timeStr, ...
                    'InputFormat','yyyy-MM-dd''T''HH:mm:ss.SSS''Z''', ...
                    'TimeZone','UTC');
            end
        end
    end
end

function roads = read_roads_geojson(fname)
% Reads a GeoJSON FeatureCollection (LineStrings/MultiLineStrings).
% Returns a struct array with fields:
%  - coords: cell array of [lat lon] arrays (one per line part)
%  - maxspeed_raw: string/char/empty
%  - highway: string/char/empty

    txt = fileread(fname);
    gj = jsondecode(txt);

    if ~isfield(gj,'features')
        error('GeoJSON missing "features". If you used geojsonseq, convert it to GeoJSON first.');
    end

    feats = gj.features;
    n = numel(feats);

    roads(n,1) = struct('coords',[],'maxspeed_raw',"",'highway',"");
    for i = 1:n
        f = feats(i);

        % Properties
        ms = "";
        hw = "";
        if isfield(f,'properties') && ~isempty(f.properties)
            if isfield(f.properties,'maxspeed') && ~isempty(f.properties.maxspeed)
                ms = string(f.properties.maxspeed);
            elseif isfield(f.properties,'tags') && isfield(f.properties.tags,'maxspeed')
                ms = string(f.properties.tags.maxspeed);
            end
            if isfield(f.properties,'highway') && ~isempty(f.properties.highway)
                hw = string(f.properties.highway);
            elseif isfield(f.properties,'tags') && isfield(f.properties.tags,'highway')
                hw = string(f.properties.tags.highway);
            end
        end

        % Geometry
        if ~isfield(f,'geometry') || isempty(f.geometry) || ~isfield(f.geometry,'type')
            continue;
        end
        gtype = string(f.geometry.type);

        parts = {};
        if gtype == "LineString"
            % coordinates: Nx2 [lon lat]
            C = f.geometry.coordinates;
            if ~isempty(C)
                lon = C(:,1); lat = C(:,2);
                parts = { [lat lon] };
            end
        elseif gtype == "MultiLineString"
            % coordinates: cell array of LineStrings
            C = f.geometry.coordinates;
            if ~isempty(C)
                parts = cell(numel(C),1);
                for k = 1:numel(C)
                    segk = C{k};
                    lon = segk(:,1); lat = segk(:,2);
                    parts{k} = [lat lon];
                end
            end
        else
            % ignore Points/Polygons
        end

        roads(i).coords = parts;
        roads(i).maxspeed_raw = ms;
        roads(i).highway = hw;
    end
end

function [seg, stats] = build_segments_from_roads(roads)
% Converts road LineStrings into individual segments with speed limit per segment.
% Output seg struct:
%  seg.lat1, seg.lon1, seg.lat2, seg.lon2, seg.latm, seg.lonm, seg.speed_kmh

    lat1 = []; lon1 = []; lat2 = []; lon2 = []; speed = [];

    for i = 1:numel(roads)
        parts = roads(i).coords;
        if isempty(parts), continue; end

        sp = parse_maxspeed_kmh(roads(i).maxspeed_raw);

        for p = 1:numel(parts)
            ll = parts{p}; % [lat lon]
            if size(ll,1) < 2, continue; end
            la = ll(:,1); lo = ll(:,2);

            lat1 = [lat1; la(1:end-1)];
            lon1 = [lon1; lo(1:end-1)];
            lat2 = [lat2; la(2:end)];
            lon2 = [lon2; lo(2:end)];
            speed = [speed; repmat(sp, numel(la)-1, 1)];
        end
    end

    seg.lat1 = lat1;
    seg.lon1 = lon1;
    seg.lat2 = lat2;
    seg.lon2 = lon2;
    seg.latm = (lat1 + lat2)/2;
    seg.lonm = (lon1 + lon2)/2;
    seg.speed_kmh = speed;

    stats.nFeatures = numel(roads);
    stats.nSegments = numel(speed);
    stats.nSegmentsWithSpeed = nnz(isfinite(speed));
end

function sp = parse_maxspeed_kmh(msRaw)
% Tries to turn OSM maxspeed values into numeric km/h.
% Handles cases like: "50", "50 km/h", "AT:urban", "walk", "signals", "none"
% You can extend mappings as needed.

    sp = NaN;

    if strlength(msRaw) == 0
        return;
    end

    s = lower(strtrim(msRaw));

    % Remove common suffixes
    s = replace(s, "km/h", "");
    s = replace(s, "kph", "");
    s = strtrim(s);

    % Country defaults (approx). These are *legal defaults*, not always correct per segment.
    % Use only if you explicitly want to assume defaults.
    % For now, we keep them NaN unless explicitly numeric.
    countryTokens = ["at:urban","at:rural","at:motorway","at:trunk"];
    if any(s == countryTokens)
        % If you want defaults uncomment:
        % switch s
        %     case "at:urban",    sp = 50;
        %     case "at:rural",    sp = 100;
        %     case "at:motorway", sp = 130;
        %     case "at:trunk",    sp = 100;
        % end
        sp = NaN;
        return;
    end

    % Non-numeric tokens
    if contains(s, "signals") || contains(s,"variable") || contains(s,"walk") || contains(s,"none")
        sp = NaN;
        return;
    end

    % Extract first number
    tok = regexp(s, '(\d+(\.\d+)?)', 'match', 'once');
    if ~isempty(tok)
        sp = str2double(tok);
        if ~isfinite(sp) || sp <= 0
            sp = NaN;
        end
    end
end

function [limit_kmh, dist_m] = match_speedlimits(lat, lon, seg, K)
% For each GPS point:
%   1) Find K nearest segment midpoints (fast)
%   2) Compute true point-to-segment distance (approx using local projection)
%   3) Choose the nearest segment with finite speed
%
% Outputs:
%   limit_kmh (Nx1)
%   dist_m    (Nx1) distance to chosen segment (meters)

    N = numel(lat);
    limit_kmh = NaN(N,1);
    dist_m = NaN(N,1);

    % Candidates only among segments with finite speed
    ok = isfinite(seg.speed_kmh) & isfinite(seg.latm) & isfinite(seg.lonm);
    latm = seg.latm(ok);
    lonm = seg.lonm(ok);
    spd  = seg.speed_kmh(ok);
    a1la = seg.lat1(ok); a1lo = seg.lon1(ok);
    a2la = seg.lat2(ok); a2lo = seg.lon2(ok);

    if isempty(latm)
        return;
    end

    useKnn = exist('knnsearch','file') == 2;

    % Convert to a roughly metric local projection around each point.
    % We'll do distance computations in meters using equirectangular approx.
    for i = 1:N
        if ~isfinite(lat(i)) || ~isfinite(lon(i)), continue; end

        if useKnn
            idx = knnsearch([latm lonm],[lat(i) lon(i)], 'K', min(K, numel(latm)));
        else
            % brute force nearest midpoints by rough degree distance
            d2 = (latm - lat(i)).^2 + (lonm - lon(i)).^2;
            [~,ord] = sort(d2,'ascend');
            idx = ord(1:min(K,numel(ord)));
        end

        % Among K candidates, compute point-to-segment distance in meters and pick the best
        bestD = inf;
        bestS = NaN;

        % Local scale factors
        lat0 = lat(i);
        m_per_deg_lat = 111132; % approx
        m_per_deg_lon = 111320 * cosd(lat0);

        px = (lon(i)) * m_per_deg_lon;
        py = (lat(i)) * m_per_deg_lat;

        for j = 1:numel(idx)
            k = idx(j);

            x1 = a1lo(k) * m_per_deg_lon; y1 = a1la(k) * m_per_deg_lat;
            x2 = a2lo(k) * m_per_deg_lon; y2 = a2la(k) * m_per_deg_lat;

            d = point_to_segment_dist(px, py, x1, y1, x2, y2);
            if d < bestD
                bestD = d;
                bestS = spd(k);
            end
        end

        if isfinite(bestD)
            dist_m(i) = bestD;
            limit_kmh(i) = bestS;
        end
    end
end

function d = point_to_segment_dist(px, py, x1, y1, x2, y2)
% Distance from point P to segment AB in 2D (meters)
    vx = x2 - x1; vy = y2 - y1;
    wx = px - x1; wy = py - y1;

    c1 = vx*wx + vy*wy;
    if c1 <= 0
        d = hypot(px-x1, py-y1);
        return;
    end
    c2 = vx*vx + vy*vy;
    if c2 <= c1
        d = hypot(px-x2, py-y2);
        return;
    end
    b = c1 / c2;
    bx = x1 + b*vx;
    by = y1 + b*vy;
    d = hypot(px-bx, py-by);
end

function d = haversine_m(lat1, lon1, lat2, lon2)
% Great-circle distance in meters (vectorized)
    R = 6371000;
    phi1 = deg2rad(lat1);
    phi2 = deg2rad(lat2);
    dphi = deg2rad(lat2 - lat1);
    dl = deg2rad(lon2 - lon1);

    a = sin(dphi/2).^2 + cos(phi1).*cos(phi2).*sin(dl/2).^2;
    c = 2 * atan2(sqrt(a), sqrt(1-a));
    d = R * c;
end
