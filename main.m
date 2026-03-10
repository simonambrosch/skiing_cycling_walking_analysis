% file = 'SkiTracker-export-24-02-2025-01-17.gpx';
file = 'C:/Users/simon/source/repos/skiing_analysis/20200215_Kreischberg.gpx';
% file = 'C:/Users/simon/source/repos/skiing_analysis/SkiTracker-export-21-12-2025-15-00_1.gpx';
xmlData = xmlread(file);

% Parse XML and extract data
osmRoot = xmlData.getDocumentElement();
trkpts = osmRoot.getElementsByTagName('trkpt');

latitudes = [];
longitudes = [];
elevations = [];
timestamps = [];

for i = 0:trkpts.getLength()-1
    trkpt = trkpts.item(i);
    
    % Get latitude and longitude attributes
    lat = str2double(trkpt.getAttribute('lat'));
    lon = str2double(trkpt.getAttribute('lon'));
    latitudes = [latitudes; lat];
    longitudes = [longitudes; lon];
    
    % Get child nodes of trkpt
    childNodes = trkpt.getChildNodes();
    for j = 0:childNodes.getLength()-1
        child = childNodes.item(j);
        
        % Check for 'ele' and 'time' elements
        if strcmp(child.getNodeName(), 'ele')
            elevations = [elevations; str2double(child.getTextContent())];
        elseif strcmp(child.getNodeName(), 'time')
            timestamps = [timestamps; char(child.getTextContent())];
        end
    end
end

% Calculate distances using the Haversine formula
R = 6371000; % Earth radius in meters
distances = zeros(length(latitudes) - 1, 1);
for i = 1:length(latitudes)-1
    lat1 = deg2rad(latitudes(i));
    lon1 = deg2rad(longitudes(i));
    lat2 = deg2rad(latitudes(i+1));
    lon2 = deg2rad(longitudes(i+1));
    
    dlat = lat2 - lat1;
    dlon = lon2 - lon1;
    
    a = sin(dlat/2)^2 + cos(lat1) * cos(lat2) * sin(dlon/2)^2;
    c = 2 * atan2(sqrt(a), sqrt(1-a));
    distances(i) = R * c; % Distance in meters
end

timestamps = datetime(timestamps, 'InputFormat', 'yyyy-MM-dd''T''HH:mm:ss''Z''');
timeIntervals = seconds(diff(timestamps(:)));

% Calculate velocities in m/s
velocities = distances ./ timeIntervals;
velocities = [0; velocities];

% plot(flip(elevations(1:end)), flip(velocities(1:end).*3.6));
plot(timestamps, velocities .* 3.6);

% Display results
disp('Distances (m):'), disp(distances);
disp('Time Intervals (s):'), disp(timeIntervals);
disp('Velocities (m/s):'), disp(velocities);

%% all files in one geoplot
folder = 'C:/Users/simon/source/repos/skiing_analysis/cycling';
if isequal(folder, 0)
    error('No folder selected.');
end

gpxFiles = dir(fullfile(folder, '*.gpx'));
if isempty(gpxFiles)
    error('No .gpx files found in: %s', folder);
end

figure;
gx = geoaxes;
hold(gx, 'on');

legendNames = strings(0);

for k = 1:numel(gpxFiles)
    filePath = fullfile(folder, gpxFiles(k).name);

    try
        xmlData = xmlread(filePath);
    catch ME
        warning('Failed to read "%s": %s', gpxFiles(k).name, ME.message);
        continue;
    end

    osmRoot = xmlData.getDocumentElement();
    trkpts = osmRoot.getElementsByTagName('trkpt');

    n = trkpts.getLength();
    if n == 0
        warning('No trkpt found in "%s". Skipping.', gpxFiles(k).name);
        continue;
    end

    latitudes  = nan(n,1);
    longitudes = nan(n,1);

    for i = 0:n-1
        trkpt = trkpts.item(i);

        latitudes(i+1)  = str2double(char(trkpt.getAttribute('lat')));
        longitudes(i+1) = str2double(char(trkpt.getAttribute('lon')));
    end

    % Remove any invalid points
    valid = isfinite(latitudes) & isfinite(longitudes);
    latitudes = latitudes(valid);
    longitudes = longitudes(valid);

    if numel(latitudes) < 2
        warning('Not enough valid points in "%s". Skipping.', gpxFiles(k).name);
        continue;
    end

    geoplot(gx, latitudes, longitudes, 'LineWidth', 1.5);
    legendNames(end+1) = string(gpxFiles(k).name);
end

geobasemap(gx, 'satellite');
title(gx, sprintf('GPX tracks in folder: %s', folder), 'Interpreter', 'none');

if ~isempty(legendNames)
    legend(gx, legendNames, 'Interpreter', 'none', 'Location', 'bestoutside');
end

%% one plot per file (GPX)
folder = 'C:/Users/simon/source/repos/skiing_analysis/cycling';
if isequal(folder, 0)
    error('No folder selected.');
end

gpxFiles = dir(fullfile(folder, '*.gpx'));
if isempty(gpxFiles)
    error('No .gpx files found in the selected folder.');
end

tracks_gpx = struct('file', {}, 'lat', {}, 'lon', {}, 'ele', {}, ...
                    'timeStr', {}, 'time', {}, 't_sec', {}, ...
                    'dt_seconds', {}, 'vel_kmh', {});

for k = numel(gpxFiles):numel(gpxFiles)
    fileName = gpxFiles(k).name;
    filePath = fullfile(folder, fileName);

    try
        xmlData = xmlread(filePath);
    catch ME
        warning('Failed to read "%s": %s', fileName, ME.message);
        continue;
    end

    osmRoot = xmlData.getDocumentElement();
    trkpts = osmRoot.getElementsByTagName('trkpt');
    n = trkpts.getLength();

    if n == 0
        warning('No track points in "%s". Skipping.', fileName);
        continue;
    end

    lat = nan(n,1);
    lon = nan(n,1);
    ele = nan(n,1);
    timeStr = strings(n,1);

    for i = 0:n-1
        trkpt = trkpts.item(i);

        lat(i+1) = str2double(char(trkpt.getAttribute('lat')));
        lon(i+1) = str2double(char(trkpt.getAttribute('lon')));

        childNodes = trkpt.getChildNodes();
        for j = 0:childNodes.getLength()-1
            child = childNodes.item(j);
            nodeName = char(child.getNodeName());

            if strcmp(nodeName, 'ele')
                ele(i+1) = str2double(char(child.getTextContent()));
            elseif strcmp(nodeName, 'time')
                timeStr(i+1) = string(char(child.getTextContent()));
            end
        end
    end

    valid = isfinite(lat) & isfinite(lon);
    lat = lat(valid);
    lon = lon(valid);
    ele = ele(valid);
    timeStr = timeStr(valid);

    if numel(lat) < 2
        warning('Not enough valid points in "%s".', fileName);
        continue;
    end

    % Fill missing elevation if needed
    if any(isnan(ele))
        ele = fillmissing(ele, 'linear', 'EndValues', 'nearest');
    end

    % Robust timestamps (UTC where possible)
    time = datetime(timeStr, 'InputFormat', 'yyyy-MM-dd''T''HH:mm:ss''Z''');

    if all(isnat(time))
        warning('No parsable timestamps in "%s". Skipping speed/dt plots.', fileName);
        continue;
    end

    % elapsed time [s] from start
    t_sec = seconds(time - time(1));

    % Delta time between consecutive points (N-1)
    dt_seconds = seconds(diff(time));

    % latlon2local ENU (includes elevation)
    lat0 = lat(1); lon0 = lon(1); h0 = ele(1);
    [xE, yN, zU] = latlon2local(lat, lon, ele, [lat0, lon0, h0]);

    d_3d = sqrt(diff(xE).^2 + diff(yN).^2 + diff(zU).^2);  % meters

    vel_seg = nan(size(d_3d));
    good = isfinite(d_3d) & isfinite(dt_seconds) & dt_seconds > 0;
    vel_seg(good) = d_3d(good) ./ dt_seconds(good);        % m/s

    vel_kmh = [NaN; vel_seg] * 3.6;                        % km/h (per-point)

    % Store
    tracks_gpx(end+1).file = fileName;
    tracks_gpx(end).lat = lat;
    tracks_gpx(end).lon = lon;
    tracks_gpx(end).ele = ele;
    tracks_gpx(end).timeStr = timeStr;
    tracks_gpx(end).time = time;
    tracks_gpx(end).t_sec = t_sec;
    tracks_gpx(end).dt_seconds = dt_seconds;
    tracks_gpx(end).vel_kmh = vel_kmh;

    % ---- Plot ----
    fig = figure('Name', fileName, 'NumberTitle', 'off');
    % tl = tiledlayout(fig, 3, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
    tl = tiledlayout(fig,1, 1, 'TileSpacing', 'compact', 'Padding', 'compact');

    % Tile 1: geoplot (manual placement into tile)
    axTmp = nexttile(tl, 1);
    pos = axTmp.Position;
    delete(axTmp);

    gx = geoaxes(fig);
    gx.Position = pos;
    geoplot(gx, lat, lon, 'LineWidth', 1.5);
    geobasemap(gx, 'satellite');
    title(gx, fileName, 'Interpreter', 'none');

    % % Tile 2: Δt vs elapsed time
    % ax2 = nexttile(tl, 2);
    % plot(ax2, t_sec(2:end), dt_seconds, 'LineWidth', 1.2);
    % grid(ax2, 'on');
    % ylabel(ax2, '\Delta t [s]');
    % xlabel(ax2, 't [s]');
    % title(ax2, 'Time difference between samples');
    % 
    % % Tile 3: velocity vs elapsed time
    % ax3 = nexttile(tl, 3);
    % plot(ax3, t_sec, vel_kmh, 'LineWidth', 1.2);
    % grid(ax3, 'on');
    % ylabel(ax3, 'Velocity [km/h]');
    % xlabel(ax3, 't [s]');
    % title(ax3, 'Velocity from local 3D distance / \Delta t');
    % 
    % % speed limits
    % yline(30);
    % yline(50);
    % yline(70);
    % yline(100);
    % yline(130);
    % 
    % % --- Link zoom/pan in ax2/ax3 to geo plot ---
    % S.gx = gx; S.ax2 = ax2; S.ax3 = ax3;
    % S.t = t_sec; S.lat = lat; S.lon = lon;
    % setappdata(fig, 'SyncData', S);
    % 
    % z = zoom(fig); z.Enable = 'on';
    % z.ActionPostCallback = @syncMapToTimeWindow;
    % 
    % p = pan(fig); p.Enable = 'on';
    % p.ActionPostCallback = @syncMapToTimeWindow;
end

fprintf('Loaded %d GPX track(s).\n', numel(tracks_gpx));


%% iSki tracker json  -- UPDATED: linked zoom + elapsed time axis
folder = 'C:/Users/simon/source/repos/skiing_analysis';
if isequal(folder, 0)
    error('No folder selected.');
end

jsonFiles = dir(fullfile(folder, '*.json'));
if isempty(jsonFiles)
    error('No .json files found in the selected folder.');
end

tracks_json = struct('file', {}, 'track_id', {}, 'lat', {}, 'lon', {}, ...
                     'ele', {}, 't_epoch', {}, 'time', {}, 't_sec', {}, ...
                     'dt_seconds', {}, 'vel', {});

for k = 1:numel(jsonFiles)

    fileName = jsonFiles(k).name;
    filePath = fullfile(folder, fileName);

    try
        J = jsondecode(fileread(filePath));
    catch ME
        warning('Failed to read "%s": %s', fileName, ME.message);
        continue;
    end

    if ~isfield(J, 'track')
        warning('"%s" has no track field.', fileName);
        continue;
    end

    try
        [lon, lat, ele, t_epoch, vel] = parseTrackString(J.track);
    catch ME
        warning('Track parse failed in "%s": %s', fileName, ME.message);
        continue;
    end

    valid = isfinite(lat) & isfinite(lon);
    lat = lat(valid);
    lon = lon(valid);
    ele = ele(valid);
    t_epoch = t_epoch(valid);
    vel = vel(valid);

    if numel(lat) < 2
        warning('Not enough valid points in "%s".', fileName);
        continue;
    end

    % Epoch → datetime (UTC) and elapsed seconds
    time = datetime(1970,1,1,0,0,0,'TimeZone','UTC') + seconds(t_epoch);
    t_sec = seconds(time - time(1));

    dt_seconds = seconds(diff(time));

    % Store
    tracks_json(end+1).file = fileName;
    tracks_json(end).track_id = (isfield(J,'track_id')) * J.track_id + (~isfield(J,'track_id')) * NaN; %#ok<NASGU>
    if isfield(J,'track_id')
        tracks_json(end).track_id = J.track_id;
    else
        tracks_json(end).track_id = NaN;
    end
    tracks_json(end).lat = lat;
    tracks_json(end).lon = lon;
    tracks_json(end).ele = ele;
    tracks_json(end).t_epoch = t_epoch;
    tracks_json(end).time = time;
    tracks_json(end).t_sec = t_sec;
    tracks_json(end).dt_seconds = dt_seconds;
    tracks_json(end).vel = vel;

    % ---- Plot ----
    fig = figure('Name', fileName, 'NumberTitle', 'off');
    tl = tiledlayout(fig, 3, 1, 'TileSpacing', 'compact', 'Padding', 'compact');

    % Tile 1: geoplot
    axTmp = nexttile(tl, 1);
    pos = axTmp.Position;
    delete(axTmp);

    gx = geoaxes(fig);
    gx.Position = pos;
    geoplot(gx, lat, lon, 'LineWidth', 1.5);
    geobasemap(gx, 'satellite');

    if isfield(J, 'track_id')
        title(gx, sprintf('%s (track_id=%g)', fileName, J.track_id), 'Interpreter','none');
    else
        title(gx, fileName, 'Interpreter','none');
    end

    % Tile 2: Δt vs elapsed time
    ax2 = nexttile(tl, 2);
    plot(ax2, t_sec(2:end), dt_seconds, 'LineWidth', 1.2);
    grid(ax2, 'on');
    ylabel(ax2, '\Delta t [s]');
    xlabel(ax2, 't [s]');
    title(ax2, 'Time difference between samples');

    % Tile 3: velocity vs elapsed time (units depend on JSON source)
    ax3 = nexttile(tl, 3);
    plot(ax3, t_sec, vel, 'LineWidth', 1.2);
    grid(ax3, 'on');
    ylabel(ax3, 'Velocity');
    xlabel(ax3, 't [s]');
    title(ax3, 'Velocity (JSON last column)');

    % --- Link zoom/pan in ax2/ax3 to geo plot ---
    S.gx = gx; S.ax2 = ax2; S.ax3 = ax3;
    S.t = t_sec; S.lat = lat; S.lon = lon;
    setappdata(fig, 'SyncData', S);

    z = zoom(fig); z.Enable = 'on';
    z.ActionPostCallback = @syncMapToTimeWindow;

    p = pan(fig); p.Enable = 'on';
    p.ActionPostCallback = @syncMapToTimeWindow;
end

fprintf('Loaded %d JSON track(s).\n', numel(tracks_json));


%% -------- helper functions --------

function [lon, lat, ele, t_epoch, vel] = parseTrackString(trackStr)
% Parses:
% "lon,lat,ele,t,vel lon,lat,ele,t,vel ..."

    pts = split(strtrim(string(trackStr)), " ");
    pts(pts == "") = [];

    n = numel(pts);
    lon = nan(n,1);
    lat = nan(n,1);
    ele = nan(n,1);
    t_epoch = nan(n,1);
    vel = nan(n,1);

    for i = 1:n
        f = split(pts(i), ",");
        if numel(f) < 5
            error('Point %d has <5 fields', i);
        end

        lon(i)     = str2double(f(1));
        lat(i)     = str2double(f(2));
        ele(i)     = str2double(f(3));
        t_epoch(i) = str2double(f(4));
        vel(i)     = str2double(f(5));
    end
end


function time = parseGpxTimes(timeStr)
% Robust GPX timestamp parser

    s = strip(string(timeStr));
    time = NaT(numel(s),1);

    % Normalize Z -> +00:00 so XXX works
    s2 = replace(s, "Z", "+00:00");

    fmts = [ ...
        "yyyy-MM-dd'T'HH:mm:ss.SSSXXX"
        "yyyy-MM-dd'T'HH:mm:ss.SSXXX"
        "yyyy-MM-dd'T'HH:mm:ss.SXXX"
        "yyyy-MM-dd'T'HH:mm:ssXXX"
        "yyyy-MM-dd'T'HH:mm:ss.SSS"
        "yyyy-MM-dd'T'HH:mm:ss"
    ];

    remaining = (s2 ~= "") & isnat(time);
    for f = 1:numel(fmts)
        idx = remaining;
        if ~any(idx), break; end
        try
            time(idx) = datetime(s2(idx), 'InputFormat', fmts(f), 'TimeZone', 'UTC');
        catch
        end
        remaining = (s2 ~= "") & isnat(time);
    end

    % final fallback: let datetime guess
    idx = (s2 ~= "") & isnat(time);
    if any(idx)
        try
            time(idx) = datetime(s2(idx), 'TimeZone', 'UTC');
        catch
        end
    end
end


function syncMapToTimeWindow(~, evd)
% Zoom/pan callback: when user changes x-limits on ax2/ax3,
% geolimits() is updated to the matching segment of the track.

    fig = ancestor(evd.Axes, 'figure');
    S = getappdata(fig, 'SyncData');
    if isempty(S) || ~isfield(S,'gx')
        return;
    end

    ax = evd.Axes;
    if ~(isequal(ax, S.ax2) || isequal(ax, S.ax3))
        return;
    end

    xl = xlim(ax); % time window [s]
    t = S.t(:);

    idx = t >= xl(1) & t <= xl(2);
    if nnz(idx) < 2
        return;
    end

    latSeg = S.lat(idx);
    lonSeg = S.lon(idx);

    % padding so it doesn't zoom too tight
    dLat = max(latSeg) - min(latSeg);
    dLon = max(lonSeg) - min(lonSeg);
    padLat = max(1e-6, 0.05 * dLat);
    padLon = max(1e-6, 0.05 * dLon);

    geolimits(S.gx, ...
        [min(latSeg)-padLat, max(latSeg)+padLat], ...
        [min(lonSeg)-padLon, max(lonSeg)+padLon]);
end