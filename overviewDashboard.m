%% Ski Track Overview Dashboard (GPX) — per file (with GPS-velocity filtering)
% - Map (GPS) color-coded: ascent / descent / flat
% - Speed vs time (filtered from GPS position @ ~1 Hz)
% - Elevation + Grade vs time (elevation filtered separately)
% - Acceleration / deceleration (from filtered speed)
% - Turning metrics: curvature + pseudo lateral accel (v^2 * kappa)
% - Stats table
% - Linked zoom/pan: all time plots share x-range and map zooms to same segment

folder = 'C:/Users/simon/source/repos/skiing_analysis';  % <-- adjust
gpxFiles = dir(fullfile(folder, '*.gpx'));
if isempty(gpxFiles)
    error('No .gpx files found in: %s', folder);
end

wgs84 = wgs84Ellipsoid('meter');

% -----------------------------
% Parameters you can tune
% -----------------------------
% Map ascent/descent classification by grade
GRADE_THRESH_PCT = 3;        % [%]

% Lift/Run heuristics (optional markers)
VZ_LIFT_MPS = 0.5;           % lift-ish if vertical speed > this [m/s]
VZ_RUN_MPS  = -0.5;          % run-ish if vertical speed < this [m/s]
V_STOP_KMH  = 1.0;           % stopped if speed < this [km/h]

% Filtering settings (1 Hz-ish)
V_MAX_MPS   = 35;            % spike cap (35 m/s ≈ 126 km/h)
MED_WIN_V   = 3;             % speed median window [samples]
MEAN_WIN_V  = 5;             % speed moving mean window [samples]
EMA_TAU_S   = 3.0;           % EMA time constant [s]

MED_WIN_ELE = 5;             % elevation median window [samples]
MEAN_WIN_ELE= 11;            % elevation moving mean window [samples]

for k = numel(gpxFiles):numel(gpxFiles)
    fileName = gpxFiles(k).name;
    filePath = fullfile(folder, fileName);

    % -----------------------------
    % Read GPX and extract lat/lon/ele/time
    % -----------------------------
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
        warning('No <trkpt> found in "%s". Skipping.', fileName);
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

    valid = isfinite(lat) & isfinite(lon) & (timeStr ~= "");
    lat = lat(valid);
    lon = lon(valid);
    ele = ele(valid);
    timeStr = timeStr(valid);

    if numel(lat) < 5
        warning('Not enough valid points in "%s".', fileName);
        continue;
    end

    % Fill missing elevation (raw) so latlon2local doesn't choke
    if any(isnan(ele))
        ele = fillmissing(ele, 'linear', 'EndValues', 'nearest');
    end

    % ---- Timestamp parsing (as you had it before) ----
    try
        time = datetime(timeStr, 'InputFormat', 'yyyy-MM-dd''T''HH:mm:ss''Z''');
    catch
        warning('Timestamp parse failed in "%s" with strict format. Skipping.', fileName);
        continue;
    end

    t_sec = seconds(time - time(1));
    dt = diff(t_sec);                     % [s], N-1

    % Identify bad dt segments
    badDt = ~(isfinite(dt) & dt > 0);

    % -----------------------------
    % Local ENU coordinates (latlon2local)
    % -----------------------------
    lat0 = lat(1); lon0 = lon(1); h0 = ele(1);
    [xE, yN, zU] = latlon2local(lat, lon, ele, [lat0, lon0, h0]);

    dx = diff(xE);
    dy = diff(yN);
    dz_raw = diff(zU);

    ds_h = hypot(dx, dy);                 % horizontal distance [m]
    ds_h(ds_h == 0) = NaN;

    % -----------------------------
    % SPEED: compute from horizontal distance only (more robust than 3D)
    % then filter: spike removal -> median -> mean -> EMA
    % -----------------------------
    v_raw = ds_h ./ dt;                   % m/s per segment
    v_raw(badDt | ~isfinite(v_raw)) = NaN;
    v_raw(v_raw > V_MAX_MPS) = NaN;       % spike cap

    v_med  = movmedian(v_raw, MED_WIN_V, 'omitnan');
    v_mean = movmean(v_med,  MEAN_WIN_V, 'omitnan');

    % EMA with tau [s], dt-aware
    v_ema = nan(size(v_mean));
    for i = 1:numel(v_mean)
        if i == 1
            v_ema(i) = v_mean(i);
        else
            if isnan(v_ema(i-1))
                v_ema(i-1) = v_mean(i-1);
            end

            if isnan(v_mean(i)) || badDt(i)
                v_ema(i) = v_ema(i-1);
            else
                a = 1 - exp(-dt(i) / EMA_TAU_S);
                v_ema(i) = a * v_mean(i) + (1 - a) * v_ema(i-1);
            end
        end
    end

    % Per-point speed vectors
    v_mps = [NaN; v_ema(:)];
    v_kmh = v_mps * 3.6;

    % -----------------------------
    % ELEVATION filtering (for grade / vertical speed)
    % -----------------------------
    ele_s = movmedian(ele, MED_WIN_ELE, 'omitnan');
    ele_s = movmean(ele_s, MEAN_WIN_ELE, 'omitnan');

    % recompute dz on filtered elevation (more stable)
    dz = diff(ele_s);

    vz_seg = dz ./ dt;                    % m/s
    vz_seg(badDt | ~isfinite(vz_seg)) = NaN;
    vz_mps = [NaN; vz_seg(:)];

    grade_seg = (dz ./ ds_h) * 100;       % percent
    grade_seg(badDt | ~isfinite(grade_seg)) = NaN;
    grade_pct = [NaN; grade_seg(:)];

    % -----------------------------
    % Acceleration / deceleration (from filtered speed)
    % -----------------------------
    a_seg = diff(v_mps) ./ diff(t_sec);   % length N-1 (but starts with NaN)
    a_mps2 = [NaN; a_seg(:)];
    a_mps2(~isfinite(a_mps2)) = NaN;

    % smooth accel lightly
    a_s = movmean(a_mps2, max(3, MEAN_WIN_V), 'omitnan');

    % -----------------------------
    % Turning metrics (curvature, pseudo lateral accel)
    % -----------------------------
    psi_seg = unwrap(atan2(dy, dx));      % radians, length N-1
    dpsi = diff(psi_seg);                 % length N-2
    ds_for_kappa = ds_h(2:end);           % length N-2
    kappa_seg2 = dpsi ./ ds_for_kappa;    % rad/m
    kappa_seg2(~isfinite(kappa_seg2)) = NaN;

    kappa = [NaN; NaN; kappa_seg2(:)];    % per-point approx

    a_lat = (v_mps.^2) .* kappa;          % pseudo lateral accel
    a_lat_s = movmean(a_lat, max(3, MEAN_WIN_V), 'omitnan');

    % -----------------------------
    % Lift/Run markers (optional)
    % -----------------------------
    isStopped = v_kmh < V_STOP_KMH;
    isLift = (vz_mps > VZ_LIFT_MPS) & ~isStopped;
    isRun  = (vz_mps < VZ_RUN_MPS)  & ~isStopped;

    % -----------------------------
    % Map coloring by grade sign (segment-based)
    % -----------------------------
    ascSeg  = grade_seg >  GRADE_THRESH_PCT;
    descSeg = grade_seg < -GRADE_THRESH_PCT;
    flatSeg = ~(ascSeg | descSeg);

    % Expand segment classification to points (simple OR with neighbors)
    ascPt  = [ascSeg; false]  | [false; ascSeg];
    descPt = [descSeg; false] | [false; descSeg];
    flatPt = [flatSeg; false] | [false; flatSeg];

    latAsc  = lat; lonAsc  = lon; latAsc(~ascPt)   = NaN; lonAsc(~ascPt)   = NaN;
    latDesc = lat; lonDesc = lon; latDesc(~descPt) = NaN; lonDesc(~descPt) = NaN;
    latFlat = lat; lonFlat = lon; latFlat(~flatPt) = NaN; lonFlat(~flatPt) = NaN;

    % -----------------------------
    % Stats
    % -----------------------------
    totalTime_s = t_sec(end) - t_sec(1);
    totalDist_m = nansum(ds_h);                    % horizontal distance
    totalDown_m = nansum(-dz(dz < 0));
    totalUp_m   = nansum( dz(dz > 0));

    vMax_kmh = max(v_kmh, [], 'omitnan');
    vAvg_kmh = mean(v_kmh(~isStopped & isfinite(v_kmh)), 'omitnan');

    gMin = min(grade_pct, [], 'omitnan');
    gMax = max(grade_pct, [], 'omitnan');

    aMin = min(a_s, [], 'omitnan');
    aMax = max(a_s, [], 'omitnan');

    turnWork = nansum(abs(kappa_seg2) .* ds_for_kappa);

    % -----------------------------
    % Plot dashboard
    % -----------------------------
    fig = figure('Name', fileName, 'NumberTitle', 'off');
    tl = tiledlayout(fig, 3, 2, 'TileSpacing', 'compact', 'Padding', 'compact');

    % (1,1) Map (geoaxes placed manually into tile)
    axTmp = nexttile(tl, 1);
    pos = axTmp.Position; delete(axTmp);

    gx = geoaxes(fig);
    gx.Position = pos;
    hold(gx, 'on');

    geoplot(gx, latFlat, lonFlat, 'LineWidth', 2.0, 'Color', [0.5 0.5 0.5]);
    geoplot(gx, latAsc,  lonAsc,  'LineWidth', 2.5, 'Color', [0.1 0.7 0.2]);
    geoplot(gx, latDesc, lonDesc, 'LineWidth', 2.5, 'Color', [0.85 0.2 0.2]);

    geobasemap(gx, 'satellite');
    title(gx, sprintf('%s (map: ascent/flat/descent)', fileName), 'Interpreter','none');

    % (1,2) Speed vs time (+ lift/run markers)
    axV = nexttile(tl, 2);
    plot(axV, t_sec, v_kmh, 'LineWidth', 1.2);
    grid(axV, 'on'); hold(axV, 'on');
    ylabel(axV, 'Speed [km/h]');
    xlabel(axV, 't [s]');
    title(axV, 'Speed vs time (filtered)');

    plot(axV, t_sec(isLift), v_kmh(isLift), '.', 'MarkerSize', 8);
    plot(axV, t_sec(isRun),  v_kmh(isRun),  '.', 'MarkerSize', 8);
    legend(axV, 'Speed', 'Lift-ish', 'Run-ish', 'Location', 'best');

    % (2,1) Elevation + Grade
    axEG = nexttile(tl, 3);
    yyaxis(axEG, 'left');
    plot(axEG, t_sec, ele_s, 'LineWidth', 1.2);
    ylabel(axEG, 'Elevation [m]');
    yyaxis(axEG, 'right');
    plot(axEG, t_sec, grade_pct, 'LineWidth', 1.0);
    ylabel(axEG, 'Grade [%]');
    grid(axEG, 'on');
    xlabel(axEG, 't [s]');
    title(axEG, 'Elevation (filtered) & grade');

    % (2,2) Acceleration / Deceleration
    axA = nexttile(tl, 4);
    plot(axA, t_sec, a_s, 'LineWidth', 1.2);
    grid(axA, 'on');
    ylabel(axA, 'a [m/s^2]');
    xlabel(axA, 't [s]');
    title(axA, 'Acceleration / deceleration (from filtered speed)');

    % (3,1) Turning metrics
    axT = nexttile(tl, 5);
    yyaxis(axT, 'left');
    plot(axT, t_sec, kappa, 'LineWidth', 1.0);
    ylabel(axT, '\kappa [rad/m]');
    yyaxis(axT, 'right');
    plot(axT, t_sec, a_lat_s, 'LineWidth', 1.0);
    ylabel(axT, 'v^2\kappa [m/s^2]');
    grid(axT, 'on');
    xlabel(axT, 't [s]');
    title(axT, 'Turning: curvature & pseudo lateral accel');

    % (3,2) Stats table
    axS = nexttile(tl, 6);
    axis(axS, 'off');

    stats = {
        'Total time [s]',                 totalTime_s
        'Total horizontal distance [m]',  totalDist_m
        'Total down [m]',                 totalDown_m
        'Total up [m]',                   totalUp_m
        'Max speed [km/h]',               vMax_kmh
        'Avg speed (moving) [km/h]',      vAvg_kmh
        'Min grade [%]',                  gMin
        'Max grade [%]',                  gMax
        'Min accel [m/s^2]',              aMin
        'Max accel [m/s^2]',              aMax
        'Turn workload (∫|κ|ds)',         turnWork
    };

    uit = uitable(fig, 'Data', stats, ...
        'ColumnName', {'Metric','Value'}, ...
        'RowName', [], ...
        'Units', 'normalized', ...
        'Position', axS.Position);
    uit.ColumnWidth = {230, 130};

    % -----------------------------
    % Link all time plots together + link zoom to map segment
    % -----------------------------
    linkaxes([axV, axEG, axA, axT], 'x');

    S = struct();
    S.gx = gx;
    S.t = t_sec(:);
    S.lat = lat(:);
    S.lon = lon(:);
    S.axTime = [axV, axEG, axA, axT];
    setappdata(fig, 'SyncData', S);

    z = zoom(fig); z.Enable = 'on'; z.ActionPostCallback = @syncMapToTimeWindow;
    p = pan(fig);  p.Enable = 'on'; p.ActionPostCallback = @syncMapToTimeWindow;

end


% ======================================================================
% Callback: zoom/pan in any time plot -> zoom map to matching segment
% ======================================================================
function syncMapToTimeWindow(~, evd)
    fig = ancestor(evd.Axes, 'figure');
    S = getappdata(fig, 'SyncData');
    if isempty(S) || ~isfield(S,'gx'), return; end

    % Only react if zoom happened on one of the time axes
    ax = evd.Axes;
    if ~any(arrayfun(@(a) isequal(ax,a), S.axTime))
        return;
    end

    xl = xlim(ax);

    % Force all time axes to adopt the same xlim (keeps them perfectly synced)
    for a = S.axTime
        try, xlim(a, xl); catch, end
    end

    t = S.t;
    idx = t >= xl(1) & t <= xl(2);
    if nnz(idx) < 2, return; end

    latSeg = S.lat(idx);
    lonSeg = S.lon(idx);

    dLat = max(latSeg) - min(latSeg);
    dLon = max(lonSeg) - min(lonSeg);
    padLat = max(1e-6, 0.05 * dLat);
    padLon = max(1e-6, 0.05 * dLon);

    geolimits(S.gx, ...
        [min(latSeg)-padLat, max(latSeg)+padLat], ...
        [min(lonSeg)-padLon, max(lonSeg)+padLon]);
end
