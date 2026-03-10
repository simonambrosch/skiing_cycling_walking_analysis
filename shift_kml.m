%% shift_kml.m
% Shifts a KML geometry (LineString or simple Polygon) so its first coordinate
% is moved to a new start location, preserving shape/scale (translation only).

clear; clc;

%% -------- User settings --------
inputKml  = "C:/Users/simon/Downloads/Sochi.kml";          % <-- your KML file
outputKml = "C:/Users/simon/Downloads/Sochi_shifted.kml"; % <-- output KML

% New start location (lat, lon) for the FIRST point in the KML coordinate list:
newStartLat = 47+(2/60)+(38.21/3600);
newStartLon = 14+(19/60)+(47.07/3600);

% Optional: if KML contains altitude and you want to keep it, leave as-is.
% If you want to force altitude to 0, set forceAltitudeZero = true.
forceAltitudeZero = false;
%% --------------------------------

%% Read KML as text
kmlText = fileread(inputKml);

%% Extract the first <coordinates>...</coordinates> block
% This grabs the first geometry coordinates block in the file.
coordBlock = regexp(kmlText, '<coordinates>\s*(.*?)\s*</coordinates>', 'tokens', 'once');
if isempty(coordBlock)
    error("No <coordinates> block found in %s", inputKml);
end
coordStr = coordBlock{1};

%% Parse coordinates (KML format: lon,lat[,alt] separated by whitespace/newlines)
% Split by whitespace to get each "lon,lat,alt" triple (or lon,lat)
items = regexp(strtrim(coordStr), '\s+', 'split');

lon = [];
lat = [];
alt = [];

for i = 1:numel(items)
    parts = split(string(items{i}), ",");
    if numel(parts) < 2
        continue;
    end
    lon(end+1,1) = str2double(parts(1)); %#ok<SAGROW>
    lat(end+1,1) = str2double(parts(2)); %#ok<SAGROW>
    if numel(parts) >= 3
        alt(end+1,1) = str2double(parts(3)); %#ok<SAGROW>
    else
        alt(end+1,1) = NaN; %#ok<SAGROW>
    end
end

if isempty(lat) || isempty(lon)
    error("Parsed 0 coordinates from the <coordinates> block.");
end

%% Compute translation so that first point moves to (newStartLat, newStartLon)
dLat = newStartLat - lat(1);
dLon = newStartLon - lon(1);

lat2 = lat + dLat;
lon2 = lon + dLon;

if forceAltitudeZero
    alt2 = zeros(size(lat2));
else
    alt2 = alt; % preserve as parsed (NaN if not present)
end

%% Rebuild coordinates string (keep original altitude presence style)
hadAltitude = any(~isnan(alt));

linesOut = strings(numel(lat2), 1);
for i = 1:numel(lat2)
    if hadAltitude
        a = alt2(i);
        if isnan(a) % if some were missing, keep 0 for those
            a = 0;
        end
        linesOut(i) = sprintf('%.9f,%.9f,%.3f', lon2(i), lat2(i), a);
    else
        linesOut(i) = sprintf('%.9f,%.9f', lon2(i), lat2(i));
    end
end

newCoordStr = join(linesOut, newline);

%% Replace ONLY the first coordinates block in the original file
% Use regexprep with 'once' behavior by doing a manual find/replace.
pattern = '<coordinates>\s*.*?\s*</coordinates>';
replacement = "<coordinates>" + newline + newCoordStr + newline + "</coordinates>";

kmlTextShifted = regexprep(kmlText, pattern, replacement, 'once');

%% Write output
fid = fopen(outputKml, 'w');
if fid < 0
    error("Could not open output file for writing: %s", outputKml);
end
fwrite(fid, kmlTextShifted, 'char');
fclose(fid);

fprintf("Done.\nInput:  %s\nOutput: %s\nShift:  dLat=%.9f, dLon=%.9f\n", ...
    inputKml, outputKml, dLat, dLon);

%% Quick sanity plot
figure('Name','KML Shift Sanity Check');
geoplot(lat, lon, '-o'); hold on;
geoplot(lat2, lon2, '-o');
geobasemap streets;
legend("Original","Shifted");
title("KML geometry before/after translation");
