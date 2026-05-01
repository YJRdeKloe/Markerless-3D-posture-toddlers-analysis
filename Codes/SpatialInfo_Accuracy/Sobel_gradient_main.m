%% Sobel_gradient_main.m
% Create SI_table.mat from raw three-view image frames.
%
% NOTE FOR REPOSITORY USERS:
% The raw toddler video frames are not shared for privacy/ethics reasons.
% Therefore this script is included for transparency, but the reproducible
% analysis starts from Data/SpatialInformation/SI_table.mat.
%
% Expected folder structure if raw frames are available locally:
% rawVideoRoot/
%   Child_1/Child_1/annotation_dataset/left/*.jpg
%   Child_1/Child_1/annotation_dataset/middle/*.jpg
%   Child_1/Child_1/annotation_dataset/right/*.jpg
%
% Output:
% projectRoot/Data/SpatialInformation/SI_table.mat
% projectRoot/Data/SpatialInformation/SI_table.csv

clear; close all; clc

%% SETTINGS
thisDir = fileparts(mfilename('fullpath'));
projectRoot = char(java.io.File(fullfile(thisDir,'..','..')).getCanonicalPath());

% CHANGE THIS ONLY IF YOU HAVE THE PRIVATE RAW FRAMES LOCALLY.
% Do not include this private folder in the public repository.
rawVideoRoot = fullfile(projectRoot, 'PrivateRawFrames_NOT_SHARED');

imgExt  = '*.jpg';
outDir  = fullfile(projectRoot, 'Data', 'SpatialInformation');
if ~exist(outDir, 'dir'); mkdir(outDir); end

if ~exist(rawVideoRoot, 'dir')
    error(['Raw video/frame folder not found:\n%s\n\n' ...
        'This is expected for the public repository, because raw toddler images/videos are not shared.\n' ...
        'Use the provided derived file instead: Data/SpatialInformation/SI_table.mat'], rawVideoRoot);
end

childDirs = dir(fullfile(rawVideoRoot, 'Child_*'));
childDirs = childDirs([childDirs.isdir]);

all_SI        = [];
all_childID   = [];
all_frameID   = [];
all_sampleIdx = [];

for c = 1:numel(childDirs)
    childName = childDirs(c).name;
    childID   = str2double(extractAfter(string(childName), "Child_"));

    annotBase = fullfile(rawVideoRoot, childName, childName, 'annotation_dataset');
    leftDir   = fullfile(annotBase, 'left');
    middleDir = fullfile(annotBase, 'middle');
    rightDir  = fullfile(annotBase, 'right');

    leftFiles   = sortStructByName(dir(fullfile(leftDir,   imgExt)));
    middleFiles = sortStructByName(dir(fullfile(middleDir, imgExt)));
    rightFiles  = sortStructByName(dir(fullfile(rightDir,  imgExt)));

    nFrames = numel(leftFiles);
    if numel(middleFiles) ~= nFrames || numel(rightFiles) ~= nFrames
        error('Number of frames does not match between cameras for %s', childName);
    end

    fprintf('Processing %s (%d framesets)\n', childName, nFrames);

    for f = 1:nFrames
        frameID_L = extractFrameNumber(leftFiles(f).name);
        frameID_M = extractFrameNumber(middleFiles(f).name);
        frameID_R = extractFrameNumber(rightFiles(f).name);

        if ~(frameID_L == frameID_M && frameID_L == frameID_R)
            error('FrameID mismatch in %s at sample %d: L=%d M=%d R=%d', ...
                childName, f, frameID_L, frameID_M, frameID_R);
        end
        frameID = frameID_L;

        frameLeft  = imread(fullfile(leftDir,   leftFiles(f).name));
        frameMid   = imread(fullfile(middleDir, middleFiles(f).name));
        frameRight = imread(fullfile(rightDir,  rightFiles(f).name));

        SI_val = compute_SI_frameset(frameLeft, frameMid, frameRight);

        all_SI(end+1,1)        = SI_val; %#ok<SAGROW>
        all_childID(end+1,1)   = childID; %#ok<SAGROW>
        all_frameID(end+1,1)   = frameID; %#ok<SAGROW>
        all_sampleIdx(end+1,1) = f; %#ok<SAGROW>
    end
end

SI_table = table(all_childID, all_frameID, all_sampleIdx, all_SI, ...
    'VariableNames', {'child','frame','sample_idx','SI'});

save(fullfile(outDir, 'SI_table.mat'), 'SI_table');
writetable(SI_table, fullfile(outDir, 'SI_table.csv'));
fprintf('Saved SI table to:\n%s\n', outDir);

%% -------- helper: robust extraction of frame number from filename --------
function frameID = extractFrameNumber(fname)
tokens = regexp(fname, '\d+', 'match');
if isempty(tokens)
    error('No digits found in filename: %s', fname);
end
frameID = str2double(tokens{end});
end

%% -------- helper: sort struct by name --------
function files = sortStructByName(files)
[~, idx] = sort({files.name});
files = files(idx);
end
