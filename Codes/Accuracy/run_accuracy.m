%% run_accuracy.m
% Spatial accuracy pipeline for markerless 3D posture estimation.
%
% This script combines the previous accuracy scripts into one reproducible pipeline:
%   1. Read GroundTruth and HybridNet keypoint files for each condition/model
%   2. Compute Euclidean keypoint errors
%   3. Save dense and long-format distance tables
%   4. Summarize accuracy overall and per keypoint
%   5. Plot aggregated overall accuracy and per-keypoint accuracy
%   6. Run the paired pretraining vs no-pretraining mixed model
%
% Expected folder structure, relative to the project root:
%
% projectRoot/
% ├── Codes/Accuracy/run_accuracy.m
% ├── Data/Accuracy/
% │   ├── Without Pretrain/Model_1/points_GroundTruth.csv
% │   ├── Without Pretrain/Model_1/points_HybridNet.csv
% │   ├── Without Pretrain/Model_1/frame_names.csv
% │   ├── ...
% │   └── With Pretrain/Model_5/...
% └── Output/Accuracy/     % created automatically if missing
%
% Notes:
% - Distances are in the same units as the input coordinates, here mm.
% - Outliers are removed only for the LME using a global 1.5 x IQR rule.
% - The LME uses paired frames across pretraining conditions.

clear; clc; close all;

%% ===================== SETTINGS =====================
conditions      = {'Without Pretrain','With Pretrain'};
condition_short = {'NoPT','PT'};
model_folders   = {'Model_1','Model_2','Model_3','Model_4','Model_5'};

keypoint_names = {'LeftEar','LeftEye','Nose','RightEye','RightEar', ...
    'TopOfSternum','RightShoulder','RightElbow','RightWrist', ...
    'LeftShoulder','LeftElbow','LeftWrist','RightHip', ...
    'LeftHip','RightKnee','LeftKnee','RightAnkle', ...
    'RightHeel','RightToe','LeftAnkle','LeftHeel','LeftToe'};

removeOutliersForLME = true;
makeFigures = true;

% Plot styling
font_axes = 14;
font_lab  = 16;
gray_shades_cond = [0.75, 0.35]; % Without Pretrain -> With Pretrain

%% ===================== PATHS =====================
thisDir = fileparts(mfilename('fullpath'));
projectRoot = char(java.io.File(fullfile(thisDir,'..','..')).getCanonicalPath());

base_data_root   = fullfile(projectRoot, 'Data', 'Accuracy');
base_output_root = fullfile(projectRoot, 'Output', 'Accuracy');
if ~exist(base_output_root,'dir'); mkdir(base_output_root); end

fprintf('\n=== Spatial accuracy pipeline ===\n');
fprintf('Project root: %s\n', projectRoot);
fprintf('Data root   : %s\n', base_data_root);
fprintf('Output root : %s\n\n', base_output_root);

%% ============================================================
% PART A: Compute Euclidean distances and save tidy tables
%% ============================================================
AllModelSummaries = table();
AllDistances = table();
num_keypoints = numel(keypoint_names);

for ci = 1:numel(conditions)
    cond = conditions{ci};

    for mi = 1:numel(model_folders)
        model = model_folders{mi};

        in_path  = fullfile(base_data_root, cond, model);
        out_path = fullfile(base_output_root, cond, model);
        if ~exist(out_path,'dir'); mkdir(out_path); end

        gt_file   = fullfile(in_path, 'points_GroundTruth.csv');
        pred_file = fullfile(in_path, 'points_HybridNet.csv');
        fn_file   = fullfile(in_path, 'frame_names.csv');

        if ~isfile(gt_file) || ~isfile(pred_file)
            warning('Missing GT/PRED for %s | %s. Skipping.', cond, model);
            continue;
        end

        GT = readmatrix(gt_file);
        PR = readmatrix(pred_file);

        % Remove header row if readmatrix converted it to NaNs
        if ~isempty(GT) && any(isnan(GT(1,:))); GT(1,:) = []; end
        if ~isempty(PR) && any(isnan(PR(1,:))); PR(1,:) = []; end

        expected_cols = num_keypoints * 3;
        if size(GT,2) ~= expected_cols || size(PR,2) ~= expected_cols
            warning('Wrong column count in %s | %s (GT=%d, PR=%d). Expected %d.', ...
                cond, model, size(GT,2), size(PR,2), expected_cols);
            continue;
        end

        n_frames = min(size(GT,1), size(PR,1));
        GT = GT(1:n_frames,:);
        PR = PR(1:n_frames,:);

        % Parse frame names into child and video-frame identifiers
        child_vec = strings(n_frames,1);
        video_frame_vec = NaN(n_frames,1);

        if isfile(fn_file)
            fn = readtable(fn_file, 'ReadVariableNames', false);
            fn = string(fn{:,1});
            fn = fn(1:min(n_frames,numel(fn)));

            [child_tmp, vframe_tmp] = parse_child_and_videoframe(fn);
            child_vec(1:numel(child_tmp)) = child_tmp;
            video_frame_vec(1:numel(vframe_tmp)) = vframe_tmp;
        else
            child_vec(:) = "NA";
            warning('No frame_names.csv found for %s | %s. child/video_frame will be NA/NaN.', cond, model);
        end

        sample_idx = (1:n_frames)';

        % Compute distance matrix: frame x keypoint
        D = NaN(n_frames, num_keypoints);
        for k = 1:num_keypoints
            cols = (k-1)*3 + (1:3);
            gt_coords = GT(:, cols);
            pr_coords = PR(:, cols);

            % Ground-truth zeros are treated as missing annotations.
            valid_mask = all(gt_coords ~= 0, 2) & all(~isnan(gt_coords), 2) & all(~isnan(pr_coords), 2);
            d = sqrt(sum((gt_coords(valid_mask,:) - pr_coords(valid_mask,:)).^2, 2));
            D(valid_mask, k) = d;
        end

        writematrix(D, fullfile(out_path, 'euclidean_distances.csv'));

        % Long-format table: one row per valid frame x keypoint
        [F,K] = ndgrid(sample_idx, 1:num_keypoints);
        T = table();
        T.condition    = repmat(string(cond), numel(D), 1);
        T.condition_short = repmat(string(condition_short{ci}), numel(D), 1);
        T.model        = repmat(string(model), numel(D), 1);
        T.sample_idx   = F(:);
        T.keypoint     = string(keypoint_names(K(:)))';
        T.distance_mm  = D(:);
        T.child        = repelem(child_vec, num_keypoints);
        T.video_frame  = repelem(video_frame_vec, num_keypoints);

        T = T(~isnan(T.distance_mm), :);
        writetable(T, fullfile(out_path, 'distances_long.csv'));

        % Overall summary per model/configuration
        S_overall = table();
        S_overall.condition = string(cond);
        S_overall.condition_short = string(condition_short{ci});
        S_overall.model = string(model);
        S_overall.median_mm = median(T.distance_mm, 'omitnan');
        S_overall.p25_mm = prctile(T.distance_mm, 25);
        S_overall.p75_mm = prctile(T.distance_mm, 75);
        S_overall.n_valid = height(T);
        writetable(S_overall, fullfile(out_path, 'summary_overall.csv'));

        % Per-keypoint summary per model/configuration
        [g, kp] = findgroups(T.keypoint);
        S_kp = table();
        S_kp.keypoint = kp;
        S_kp.median_mm = splitapply(@(x) median(x,'omitnan'), T.distance_mm, g);
        S_kp.p25_mm    = splitapply(@(x) prctile(x,25),        T.distance_mm, g);
        S_kp.p75_mm    = splitapply(@(x) prctile(x,75),        T.distance_mm, g);
        S_kp.n_valid   = splitapply(@numel, T.distance_mm, g);
        writetable(S_kp, fullfile(out_path, 'summary_per_keypoint.csv'));

        AllModelSummaries = [AllModelSummaries; S_overall]; %#ok<AGROW>
        AllDistances = [AllDistances; T]; %#ok<AGROW>

        fprintf('Done: %s | %s | median %.2f mm | N=%d\n', ...
            cond, model, S_overall.median_mm, S_overall.n_valid);
    end
end

if isempty(AllDistances)
    error('No distances were computed. Check folder names and input files.');
end

writetable(AllModelSummaries, fullfile(base_output_root, 'AllModels_overall_summary.csv'));
writetable(AllDistances, fullfile(base_output_root, 'AllDistances_long.csv'));
fprintf('\nSaved combined tables.\n');

%% ============================================================
% PART B: Aggregate across the 5 configurations
%% ============================================================
T_agg = aggregate_overall_across_models(AllModelSummaries, conditions, model_folders);
writetable(T_agg, fullfile(base_output_root, 'Accuracy_AggregatedAcross5Configs_Values.csv'));

T_kp_agg = aggregate_keypoints_across_models(base_output_root, conditions, model_folders, keypoint_names);
writetable(T_kp_agg, fullfile(base_output_root, 'Accuracy_PerKeypoint_AggregatedAcross5Configs.csv'));

%% ============================================================
% PART C: Figures
%% ============================================================
if makeFigures
    plot_overall_accuracy(T_agg, base_output_root, gray_shades_cond, font_axes, font_lab);
    plot_keypoint_accuracy(T_kp_agg, base_output_root, conditions, gray_shades_cond, font_axes, font_lab);
end

%% ============================================================
% PART D: Paired LME for pretraining effect
%% ============================================================
ALL = AllDistances;
ALL.child = string(ALL.child);
ALL.child_num = double(extractAfter(ALL.child, "Child_"));
ALL.keypoint = categorical(string(ALL.keypoint));
ALL.model = categorical(string(ALL.model));
ALL.condition_short = categorical(string(ALL.condition_short), condition_short);
ALL.distance_mm = double(ALL.distance_mm);
ALL.video_frame = double(ALL.video_frame);

% Paired frame identifier. Same video frame across conditions is treated as the same frame.
ALL.frame_id = categorical(strcat("C", string(ALL.child_num), "_F", string(ALL.video_frame)));

% Keep only valid parsed child/frame rows.
ALL = ALL(~isnan(ALL.child_num) & ~isnan(ALL.video_frame), :);

% Enforce paired frames across conditions.
[G, frameKeys] = findgroups(ALL.frame_id);
hasNoPT = splitapply(@(x) any(x=="NoPT"), string(ALL.condition_short), G);
hasPT   = splitapply(@(x) any(x=="PT"),   string(ALL.condition_short), G);
keepFrame_id = frameKeys(hasNoPT & hasPT);
ALL = ALL(ismember(ALL.frame_id, keepFrame_id), :);
fprintf('\nRows after enforcing paired frames: %d\n', height(ALL));

if removeOutliersForLME
    Q1 = prctile(ALL.distance_mm, 25);
    Q3 = prctile(ALL.distance_mm, 75);
    IQRv = Q3 - Q1;
    low = Q1 - 1.5*IQRv;
    high = Q3 + 1.5*IQRv;
    isOut = (ALL.distance_mm < low) | (ALL.distance_mm > high);
    fprintf('LME outlier bounds: [%.3f, %.3f] | removed %.2f%%\n', low, high, 100*mean(isOut));
    ALL = ALL(~isOut,:);
end

writetable(ALL, fullfile(base_output_root, 'AllDistances_long_PairedForLME.csv'));

formula  = 'distance_mm ~ condition_short + (1|child_num) + (1|keypoint) + (1|model) + (1|frame_id)';
formula0 = 'distance_mm ~ 1 + (1|child_num) + (1|keypoint) + (1|model) + (1|frame_id)';

lme  = fitlme(ALL, formula,  'FitMethod','ML');
lme0 = fitlme(ALL, formula0, 'FitMethod','ML');
cmp = compare(lme0, lme);

fprintf('\n--- LME: condition effect ---\n');
disp(lme);
fprintf('\n--- Likelihood-ratio test ---\n');
disp(cmp);

coef_table = dataset2table(lme.Coefficients);
writetable(coef_table, fullfile(base_output_root, 'LME_PretrainEffect_Coefficients.csv'));

cmp_table = table();
cmp_table.Model   = ["lme0"; "lme"];
cmp_table.DF      = cmp.DF(:);
cmp_table.AIC     = cmp.AIC(:);
cmp_table.BIC     = cmp.BIC(:);
cmp_table.LogLik  = cmp.LogLik(:);
cmp_table.LRStat  = cmp.LRStat(:);
cmp_table.deltaDF = cmp.deltaDF(:);
cmp_table.pValue  = cmp.pValue(:);

writetable(cmp_table, fullfile(base_output_root, 'LME_PretrainEffect_ModelComparison.csv'));

fprintf('\nAll done.\n');

%% ============================================================
% LOCAL FUNCTIONS
%% ============================================================
function [child_vec, vframe_vec] = parse_child_and_videoframe(fn)
    n = numel(fn);
    child_vec  = strings(n,1);
    vframe_vec = NaN(n,1);

    for i = 1:n
        s = fn(i);

        % Child identifier: first try Child_1 / Child1 anywhere in path.
        tok = regexp(s, 'Child[_\s]?(\d+)', 'tokens', 'once', 'ignorecase');
        if ~isempty(tok)
            child_vec(i) = "Child_" + tok{1};
        else
            parts = split(s, '/');
            if numel(parts) >= 1
                child_vec(i) = string(parts(1));
            else
                child_vec(i) = "NA";
            end
        end

        % Video frame identifier.
        tok = regexp(s, 'Frame_(\d+)\.jpg', 'tokens', 'once', 'ignorecase');
        if ~isempty(tok)
            vframe_vec(i) = str2double(tok{1});
        end
    end
end

function T_agg = aggregate_overall_across_models(S, conditions, models)
    M = NaN(numel(conditions), numel(models));
    N = NaN(size(M));

    for ci = 1:numel(conditions)
        for mi = 1:numel(models)
            idx = string(S.condition) == string(conditions{ci}) & string(S.model) == string(models{mi});
            if any(idx)
                M(ci,mi) = S.median_mm(find(idx,1));
                N(ci,mi) = S.n_valid(find(idx,1));
            end
        end
    end

    T_agg = table();
    T_agg.condition = string(conditions(:));
    T_agg.N_iterations = sum(~isnan(M),2);
    T_agg.median_mm = median(M, 2, 'omitnan');
    T_agg.p25_mm = prctile(M, 25, 2);
    T_agg.p75_mm = prctile(M, 75, 2);
    T_agg.total_n_valid = sum(N, 2, 'omitnan');
end

function T_kp_agg = aggregate_keypoints_across_models(base_output_root, conditions, models, keypoint_names)
    T_kp_agg = table();

    for ci = 1:numel(conditions)
        cond = conditions{ci};
        M = NaN(numel(keypoint_names), numel(models));
        P25 = NaN(size(M));
        P75 = NaN(size(M));

        for mi = 1:numel(models)
            f = fullfile(base_output_root, cond, models{mi}, 'summary_per_keypoint.csv');
            if ~isfile(f), continue; end
            S = readtable(f);
            for ki = 1:numel(keypoint_names)
                idx = string(S.keypoint) == string(keypoint_names{ki});
                if any(idx)
                    M(ki,mi) = S.median_mm(find(idx,1));
                    P25(ki,mi) = S.p25_mm(find(idx,1));
                    P75(ki,mi) = S.p75_mm(find(idx,1));
                end
            end
        end

        T = table();
        T.condition = repmat(string(cond), numel(keypoint_names), 1);
        T.keypoint = string(keypoint_names(:));
        T.median_mm = median(M, 2, 'omitnan');
        T.p25_mm = prctile(M, 25, 2);
        T.p75_mm = prctile(M, 75, 2);
        T.N_iterations = sum(~isnan(M),2);

        T_kp_agg = [T_kp_agg; T]; %#ok<AGROW>
    end
end

function plot_overall_accuracy(T_agg, out_dir, gray_shades_cond, font_axes, font_lab)
    h = figure('Color','w','Position',[120 120 650 450]); hold on;
    b = bar(T_agg.median_mm, 'FaceColor','flat', 'EdgeColor','k', 'LineWidth',1);
    for ci = 1:height(T_agg)
        b.CData(ci,:) = repmat(gray_shades_cond(ci), 1, 3);
    end

    L = T_agg.median_mm - T_agg.p25_mm;
    U = T_agg.p75_mm - T_agg.median_mm;
    errorbar(1:height(T_agg), T_agg.median_mm, L, U, 'k.', 'LineWidth',1.6, 'CapSize',12);

    xticks(1:height(T_agg));
    xticklabels(T_agg.condition);
    ylabel('Median Euclidean distance (mm)', 'FontSize', font_lab);
    xlabel('Training condition', 'FontSize', font_lab);
    set(gca, 'FontSize', font_axes);
    grid on; box on;

    exportgraphics(h, fullfile(out_dir, 'Figure_Accuracy_AggregatedAcross5Configs_WithVsWithoutPretrain.pdf'), 'ContentType','vector');
end

function plot_keypoint_accuracy(T_kp, out_dir, conditions, gray_shades_cond, font_axes, font_lab)
    % Sort by With Pretrain median if available.
    T_PT = T_kp(string(T_kp.condition)==string(conditions{2}),:);
    [~, sort_idx] = sort(T_PT.median_mm, 'ascend');
    keypoints_sorted = T_PT.keypoint(sort_idx);

    M = NaN(numel(keypoints_sorted), numel(conditions));
    P25 = NaN(size(M));
    P75 = NaN(size(M));

    for ci = 1:numel(conditions)
        T = T_kp(string(T_kp.condition)==string(conditions{ci}),:);
        for ki = 1:numel(keypoints_sorted)
            idx = T.keypoint == keypoints_sorted(ki);
            if any(idx)
                M(ki,ci) = T.median_mm(find(idx,1));
                P25(ki,ci) = T.p25_mm(find(idx,1));
                P75(ki,ci) = T.p75_mm(find(idx,1));
            end
        end
    end

    h = figure('Color','w','Position',[100 100 1400 550]); hold on;
    b = bar(M, 'grouped');
    for ci = 1:numel(conditions)
        b(ci).FaceColor = repmat(gray_shades_cond(ci), 1, 3);
        b(ci).EdgeColor = 'k';
        b(ci).LineWidth = 1;
    end

    ngroups = numel(keypoints_sorted);
    nbars = numel(conditions);
    groupwidth = min(0.8, nbars/(nbars + 1.5));
    for ci = 1:nbars
        x = (1:ngroups) - groupwidth/2 + (2*ci-1)*groupwidth/(2*nbars);
        medv = M(:,ci);
        err_low = medv - P25(:,ci);
        err_high = P75(:,ci) - medv;
        errorbar(x, medv, err_low, err_high, 'k.', 'LineWidth', 1.2, 'CapSize', 8);
    end

    xticks(1:ngroups);
    xticklabels(keypoints_sorted);
    xtickangle(35);
    ylabel('Median Euclidean distance (mm)', 'FontSize', font_lab);
    xlabel('Keypoint', 'FontSize', font_lab);
    legend(conditions, 'Location','northeast', 'FontSize', font_axes);
    set(gca, 'FontSize', font_axes);
    grid on; box on;

    exportgraphics(h, fullfile(out_dir, 'Figure_Accuracy_PerKeypoint_AggregatedAcross5Configs.pdf'), 'ContentType','vector');
end
