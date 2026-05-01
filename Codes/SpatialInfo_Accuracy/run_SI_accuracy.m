%% nKP_SI_Accuracy.m
% Spatial Information (SI), pose visibility (n_kp), and spatial accuracy.
%
% Expected folder structure:
% projectRoot/
%   Codes/SpatialInfo_Accuracy/nKP_SI_Accuracy.m
%   Data/SpatialInformation/SI_table.mat
%   Output/Accuracy/Without Pretrain/Model_1/distances_long.csv
%   Output/Accuracy/With Pretrain/Model_1/distances_long.csv
%   Output/SpatialInfo_Accuracy/   (created automatically)
%
% This script does NOT require access to the raw videos. It starts from the
% derived SI_table and the accuracy output tables.

clear; close all; clc

%% ===================== SETTINGS =====================
thisDir = fileparts(mfilename('fullpath'));
projectRoot = char(java.io.File(fullfile(thisDir,'..','..')).getCanonicalPath());

binWidth_SI  = 0.5;
removeOutliers = true;
saveFig        = true;
saveTables     = true;
fitMixedModels = true;
doLogChecks    = false;

makeFig_SI_vs_Acc_keypoint = true;
makeFig_nkp_distribution   = true;
makeFig_Acc_vs_nkp_frame   = true;
makeFig_SI_vs_nkp_sanity   = true;

conditions = {'Without Pretrain','With Pretrain'};
model_folders = {'Model_1','Model_2','Model_3','Model_4','Model_5'};

siMatFile = fullfile(projectRoot, 'Data', 'SpatialInformation', 'SI_table.mat');
baseAccuracyOutput = fullfile(projectRoot, 'Output', 'Accuracy');
outDir = fullfile(projectRoot, 'Output', 'SpatialInfo_Accuracy');
if ~exist(outDir, 'dir'); mkdir(outDir); end

tag = ternary(removeOutliers,'_outliersRemoved','_raw');

fprintf('\n=== Visibility + SI × Accuracy pipeline ===\n');
fprintf('Project root: %s\n', projectRoot);
fprintf('SI table    : %s\n', siMatFile);
fprintf('Accuracy dir: %s\n', baseAccuracyOutput);
fprintf('Output dir  : %s\n\n', outDir);

%% ===================== LOAD SI TABLE =====================
if ~exist(siMatFile, 'file')
    error('Cannot find SI_table.mat at: %s', siMatFile);
end
S = load(siMatFile);
if ~isfield(S, 'SI_table')
    error('SI_table.mat must contain a variable named SI_table.');
end
SI_table = S.SI_table;

reqSI = {'child','frame','SI'};
for v = 1:numel(reqSI)
    if ~ismember(reqSI{v}, SI_table.Properties.VariableNames)
        error('SI_table missing variable: %s', reqSI{v});
    end
end

SI_table.child = double(SI_table.child);
SI_table.frame = double(SI_table.frame);
SI_table.SI    = double(SI_table.SI);

% Save a CSV copy for open/reusable data sharing.
outSIcsv = fullfile(projectRoot, 'Data', 'SpatialInformation', 'SI_table.csv');
writetable(SI_table, outSIcsv);
fprintf('Loaded SI_table: %d rows | children: %s | SI range: [%.3f, %.3f]\n', ...
    height(SI_table), mat2str(unique(SI_table.child)'), min(SI_table.SI), max(SI_table.SI));
fprintf('Saved CSV copy: %s\n\n', outSIcsv);

%% ===================== SI DISTRIBUTION =====================
fprintf('=== SI distribution (within-child) ===\n');
kidsSI = unique(SI_table.child);
for ii = 1:numel(kidsSI)
    c = kidsSI(ii);
    si = SI_table.SI(SI_table.child == c);
    si = si(~isnan(si));
    fprintf('Child %d: median=%.3f, IQR=[%.3f, %.3f], range=[%.3f, %.3f], N=%d frames\n', ...
        c, median(si), prctile(si,25), prctile(si,75), min(si), max(si), numel(si));
end
si_all = SI_table.SI(~isnan(SI_table.SI));
fprintf('Pooled: median=%.3f, IQR=[%.3f, %.3f], range=[%.3f, %.3f], N=%d frames\n\n', ...
    median(si_all), prctile(si_all,25), prctile(si_all,75), min(si_all), max(si_all), numel(si_all));

%% ===================== RUN EACH CONDITION =====================
modelSummaryRows = table();

for ci = 1:numel(conditions)
    condName = conditions{ci};
    condTag = matlab.lang.makeValidName(strrep(condName,' ','_'));
    accBaseDir = fullfile(baseAccuracyOutput, condName);

    fprintf('\n============================================================\n');
    fprintf('CONDITION: %s\n', condName);
    fprintf('Accuracy input: %s\n', accBaseDir);
    fprintf('============================================================\n\n');

    %% LOAD + POOL ACCURACY TABLES
    ACC_all = table();

    for mi = 1:numel(model_folders)
        model = model_folders{mi};
        accFile = fullfile(accBaseDir, model, 'distances_long.csv');
        if ~exist(accFile,'file')
            warning('Missing distances_long.csv: %s (skipping)', accFile);
            continue;
        end

        T = readtable(accFile);
        reqACC = {'child','video_frame','keypoint','distance_mm'};
        for v = 1:numel(reqACC)
            if ~ismember(reqACC{v}, T.Properties.VariableNames)
                error('Accuracy table %s missing variable: %s', accFile, reqACC{v});
            end
        end

        T.child       = string(T.child);
        T.video_frame = double(T.video_frame);
        T.distance_mm = double(T.distance_mm);
        T.keypoint    = string(T.keypoint);
        T.child_num   = double(extractAfter(T.child, "Child_"));
        T.model       = repmat(string(model), height(T), 1);

        ACC_all = [ACC_all; T]; %#ok<AGROW>
        fprintf('Loaded: %s | rows=%d | median=%.3f | range=[%.3f, %.3f]\n', ...
            model, height(T), median(T.distance_mm,'omitnan'), min(T.distance_mm), max(T.distance_mm));
    end

    if isempty(ACC_all)
        warning('No accuracy tables loaded for %s. Skipping condition.', condName);
        continue;
    end

    fprintf('\nPooled ACC: %d rows | children: %s | models: %s\n\n', ...
        height(ACC_all), mat2str(unique(ACC_all.child_num)'), mat2str(unique(ACC_all.model)'));

    %% PRE-JOIN OVERLAP CHECK
    fprintf('--- Pre-join overlap check (per child; pooled ACC frames) ---\n');
    childList = intersect(unique(SI_table.child), unique(ACC_all.child_num));
    for i = 1:numel(childList)
        c = childList(i);
        si_frames  = unique(SI_table.frame(SI_table.child==c));
        acc_frames = unique(ACC_all.video_frame(ACC_all.child_num==c));
        overlap = numel(intersect(si_frames, acc_frames));
        fprintf('Child %d: SI frames=%d, ACC frames=%d, overlap=%d\n', ...
            c, numel(si_frames), numel(acc_frames), overlap);
    end
    fprintf('\n');

    %% JOIN SI + ACCURACY
    SI_ACC = innerjoin(ACC_all, SI_table, ...
        'LeftKeys',  {'child_num','video_frame'}, ...
        'RightKeys', {'child','frame'});

    SI_ACC.keypoint = categorical(SI_ACC.keypoint);
    SI_ACC.model    = categorical(SI_ACC.model);
    SI_ACC.frame_id = categorical(strcat("C", string(SI_ACC.child_num), ...
        "_F", string(SI_ACC.video_frame), "_M", string(SI_ACC.model)));

    fprintf('Joined keypoint-level table (RAW): %d rows | Missing SI: %d\n', ...
        height(SI_ACC), sum(isnan(SI_ACC.SI)));
    fprintf('SI range joined: [%.3f, %.3f] | distance range joined: [%.3f, %.3f]\n\n', ...
        min(SI_ACC.SI), max(SI_ACC.SI), min(SI_ACC.distance_mm), max(SI_ACC.distance_mm));

    %% OUTLIER REMOVAL
    if removeOutliers
        Q1   = prctile(SI_ACC.distance_mm, 25);
        Q3   = prctile(SI_ACC.distance_mm, 75);
        IQRv = Q3 - Q1;
        low  = Q1 - 1.5*IQRv;
        high = Q3 + 1.5*IQRv;
        isOut = (SI_ACC.distance_mm < low) | (SI_ACC.distance_mm > high);

        fprintf('Outlier rule: global 1.5×IQR\n');
        fprintf('Q1=%.3f, Q3=%.3f, IQR=%.3f => bounds [%.3f, %.3f]\n', Q1, Q3, IQRv, low, high);
        fprintf('Outliers flagged: %d (%.2f%%)\n', sum(isOut), 100*mean(isOut));
        SI_ACC_clean = SI_ACC(~isOut,:);
        fprintf('Rows after outlier removal: %d | new distance range: [%.3f, %.3f]\n\n', ...
            height(SI_ACC_clean), min(SI_ACC_clean.distance_mm), max(SI_ACC_clean.distance_mm));
    else
        SI_ACC_clean = SI_ACC;
        fprintf('Outlier removal OFF: using raw keypoint-level data.\n\n');
    end

    %% FRAME-LEVEL TABLE
    Gf = findgroups(SI_ACC_clean.child_num, SI_ACC_clean.video_frame, SI_ACC_clean.model);
    frame_median_mm = splitapply(@(x) median(x,'omitnan'), SI_ACC_clean.distance_mm, Gf);
    n_kp            = splitapply(@numel, SI_ACC_clean.distance_mm, Gf);
    SI_frame        = splitapply(@(x) median(x,'omitnan'), SI_ACC_clean.SI, Gf);
    child_u         = splitapply(@(x) x(1), SI_ACC_clean.child_num, Gf);
    frame_u         = splitapply(@(x) x(1), SI_ACC_clean.video_frame, Gf);
    model_u         = splitapply(@(x) x(1), SI_ACC_clean.model, Gf);

    Tframe = table(child_u, frame_u, model_u, SI_frame, n_kp, frame_median_mm, ...
        'VariableNames', {'child_num','video_frame','model','SI','n_kp','frame_median_mm'});

    fprintf('Frame-level table: %d rows (child×frame×model)\n', height(Tframe));
    fprintf('n_kp range [%d, %d], median=%.1f\n\n', min(Tframe.n_kp), max(Tframe.n_kp), median(Tframe.n_kp));

    %% SANITY CHECK: SI vs n_kp
    fprintf('=== Sanity check: SI vs n_kp (Spearman) ===\n');
    valid = ~isnan(Tframe.SI) & ~isnan(Tframe.n_kp);
    [rho_all, p_all] = corr(Tframe.SI(valid), Tframe.n_kp(valid), 'Type','Spearman', 'Rows','complete');
    fprintf('Pooled child×frame×model: rho=%.3f, p=%.3g, N=%d\n', rho_all, p_all, sum(valid));

    Gcf = findgroups(Tframe.child_num, Tframe.video_frame);
    SI_cf    = splitapply(@(x) median(x,'omitnan'), Tframe.SI,  Gcf);
    nkp_cf   = splitapply(@(x) median(x,'omitnan'), Tframe.n_kp, Gcf);
    child_cf = splitapply(@(x) x(1), Tframe.child_num, Gcf);
    v2 = ~isnan(SI_cf) & ~isnan(nkp_cf);
    [rho_cf, p_cf] = corr(SI_cf(v2), nkp_cf(v2), 'Type','Spearman', 'Rows','complete');
    fprintf('Collapsed child×frame: rho=%.3f, p=%.3g, N=%d\n\n', rho_cf, p_cf, sum(v2));

    sanityFile = fullfile(outDir, sprintf('SI_vs_nkp_Spearman_%s%s.txt', condTag, tag));
    fid = fopen(sanityFile,'w');
    fprintf(fid, 'Pooled child×frame×model: rho=%.6f, p=%.6g, N=%d\n', rho_all, p_all, sum(valid));
    fprintf(fid, 'Collapsed child×frame: rho=%.6f, p=%.6g, N=%d\n', rho_cf, p_cf, sum(v2));
    fclose(fid);

    %% MERGE n_kp INTO KEYPOINT-LEVEL TABLE
    Tframe_key = Tframe(:, {'child_num','video_frame','model','n_kp'});
    SI_ACC_clean = outerjoin(SI_ACC_clean, Tframe_key, ...
        'Keys', {'child_num','video_frame','model'}, ...
        'MergeKeys', true, 'Type','left');

    if ~ismember('n_kp', SI_ACC_clean.Properties.VariableNames)
        error('n_kp merge failed.');
    end

    %% SAVE TABLES
    if saveTables
        outKeypoint = fullfile(outDir, sprintf('SI_ACC_keypointLevel_POOLED_%s%s.csv', condTag, tag));
        outFrame    = fullfile(outDir, sprintf('SI_ACC_frameLevel_POOLED_%s%s.csv', condTag, tag));
        writetable(SI_ACC_clean, outKeypoint);
        writetable(Tframe, outFrame);
        fprintf('Saved tables:\n- %s\n- %s\n\n', outKeypoint, outFrame);
    end

    %% FIGURES
    if makeFig_SI_vs_Acc_keypoint
        [hFigAccSI, binCenters_plot, ~, ~, ~, n_plot] = make_binned_SI_accuracy_figure(SI_ACC_clean, binWidth_SI);
        if saveFig
            figFile = fullfile(outDir, sprintf('Accuracy_vs_SI_binned_POOLED_%s%s.pdf', condTag, tag));
            exportgraphics(hFigAccSI, figFile, 'ContentType','vector');
            fprintf('Saved figure: %s\n', figFile);

            hFigN = figure('Color','w','ToolBar','none','MenuBar','none'); hold on;
            plot(binCenters_plot, n_plot, '-k', 'LineWidth', 1.5);
            xlabel('Spatial Information (SI)','FontSize',16);
            ylabel('Number of observations','FontSize',16);
            set(gca,'FontSize',14,'LineWidth',1.2); box on; hold off;
            figFileN = fullfile(outDir, sprintf('N_per_SIbin_POOLED_%s%s.pdf', condTag, tag));
            exportgraphics(hFigN, figFileN, 'ContentType','vector');
            fprintf('Saved figure: %s\n', figFileN);
        end
    end

    if makeFig_nkp_distribution
        hFigNKP = figure('Color','w','ToolBar','none','MenuBar','none'); hold on;
        histogram(Tframe.n_kp);
        xlabel('Number of detected keypoints per frame','FontSize',16);
        ylabel('Number of frames (child×frame×model)','FontSize',16);
        set(gca,'FontSize',14,'LineWidth',1.2); box on; hold off;
        if saveFig
            figFile = fullfile(outDir, sprintf('NKeypoints_distribution_POOLED_%s%s.pdf', condTag, tag));
            exportgraphics(hFigNKP, figFile, 'ContentType','vector');
            fprintf('Saved figure: %s\n', figFile);
        end
    end

    if makeFig_Acc_vs_nkp_frame
        hFigVis = make_binned_visibility_figure(Tframe);
        if saveFig
            figFile = fullfile(outDir, sprintf('Accuracy_vs_nKeypoints_frameMedian_POOLED_%s%s.pdf', condTag, tag));
            exportgraphics(hFigVis, figFile, 'ContentType','vector');
            fprintf('Saved figure: %s\n', figFile);
        end
    end

    if makeFig_SI_vs_nkp_sanity
        hFigSIN = figure('Color','w','ToolBar','none','MenuBar','none'); hold on;
        scatter(Tframe.SI, Tframe.n_kp, 12, 'filled');
        xlabel('Spatial Information (SI)','FontSize',16);
        ylabel('Number of detected keypoints per frame','FontSize',16);
        set(gca,'FontSize',14,'LineWidth',1.2); box on; hold off;
        if saveFig
            figFile = fullfile(outDir, sprintf('SI_vs_nKeypoints_POOLED_%s%s.pdf', condTag, tag));
            exportgraphics(hFigSIN, figFile, 'ContentType','vector');
            fprintf('Saved figure: %s\n', figFile);
        end
    end

    %% MIXED MODELS
    if fitMixedModels
        disp('=== Mixed models (KEYPOINT-LEVEL; main inferential analyses) ===');

        lme_kp_SI = fitlme(SI_ACC_clean, ...
            'distance_mm ~ SI + (1|child_num) + (1|frame_id) + (1|keypoint)', ...
            'FitMethod','ML');
        lme_kp_VIS = fitlme(SI_ACC_clean, ...
            'distance_mm ~ n_kp + (1|child_num) + (1|frame_id) + (1|keypoint)', ...
            'FitMethod','ML');
        lme_kp_BOTH = fitlme(SI_ACC_clean, ...
            'distance_mm ~ SI + n_kp + (1|child_num) + (1|frame_id) + (1|keypoint)', ...
            'FitMethod','ML');

        fprintf('\nLME_KP_SI\n'); disp(lme_kp_SI);
        fprintf('\nLME_KP_VIS\n'); disp(lme_kp_VIS);
        fprintf('\nLME_KP_BOTH\n'); disp(lme_kp_BOTH);

        cmp_SI_BOTH  = compare(lme_kp_SI,  lme_kp_BOTH);
        cmp_VIS_BOTH = compare(lme_kp_VIS, lme_kp_BOTH);

        fprintf('\nCompare KP: SI-only vs BOTH\n'); disp(cmp_SI_BOTH);
        fprintf('\nCompare KP: VIS-only vs BOTH\n'); disp(cmp_VIS_BOTH);
        fprintf('KP SI-only:  AIC=%.1f, BIC=%.1f\n', lme_kp_SI.ModelCriterion.AIC,  lme_kp_SI.ModelCriterion.BIC);
        fprintf('KP VIS-only: AIC=%.1f, BIC=%.1f\n', lme_kp_VIS.ModelCriterion.AIC, lme_kp_VIS.ModelCriterion.BIC);
        fprintf('KP BOTH:     AIC=%.1f, BIC=%.1f\n', lme_kp_BOTH.ModelCriterion.AIC, lme_kp_BOTH.ModelCriterion.BIC);

        % Save model coefficient and comparison tables.
        writetable(coefficientsToTable(lme_kp_SI.Coefficients), ...
            fullfile(outDir, sprintf('LME_KP_SI_coefficients_%s%s.csv', condTag, tag)));
        writetable(coefficientsToTable(lme_kp_VIS.Coefficients), ...
            fullfile(outDir, sprintf('LME_KP_VIS_coefficients_%s%s.csv', condTag, tag)));
        writetable(coefficientsToTable(lme_kp_BOTH.Coefficients), ...
            fullfile(outDir, sprintf('LME_KP_BOTH_coefficients_%s%s.csv', condTag, tag)));
        writetable(comparisonToTable(cmp_SI_BOTH), ...
            fullfile(outDir, sprintf('Compare_KP_SI_vs_BOTH_%s%s.csv', condTag, tag)));
        writetable(comparisonToTable(cmp_VIS_BOTH), ...
            fullfile(outDir, sprintf('Compare_KP_VIS_vs_BOTH_%s%s.csv', condTag, tag)));

        % Compact summary table for paper checking.
        modelSummaryRows = [modelSummaryRows; makeModelSummaryRow(condName, 'SI_only',  lme_kp_SI)]; %#ok<AGROW>
        modelSummaryRows = [modelSummaryRows; makeModelSummaryRow(condName, 'VIS_only', lme_kp_VIS)]; %#ok<AGROW>
        modelSummaryRows = [modelSummaryRows; makeModelSummaryRow(condName, 'BOTH',     lme_kp_BOTH)]; %#ok<AGROW>

        if doLogChecks
            SI_ACC_clean.log_err = log(SI_ACC_clean.distance_mm);
            lme_kp_BOTH_log = fitlme(SI_ACC_clean, ...
                'log_err ~ SI + n_kp + (1|child_num) + (1|frame_id) + (1|keypoint)', ...
                'FitMethod','ML');
            disp(lme_kp_BOTH_log);
        end
    end
end

if ~isempty(modelSummaryRows)
    outSummary = fullfile(outDir, sprintf('LME_model_summary_all_conditions%s.csv', tag));
    writetable(modelSummaryRows, outSummary);
    fprintf('\nSaved compact LME summary: %s\n', outSummary);
end

fprintf('\nAll done.\n');

%% ===================== LOCAL HELPERS =====================
function out = ternary(cond, a, b)
if cond, out = a; else, out = b; end
end

function T = coefficientsToTable(C)
% Robustly convert MATLAB's LME coefficients object to a writable table.
if istable(C)
    T = C;
elseif isa(C, 'dataset')
    T = dataset2table(C);
elseif isstruct(C)
    T = struct2table(C);
else
    try
        T = dataset2table(C);
    catch
        try
            T = struct2table(C);
        catch
            T = table(string(evalc('disp(C)')), 'VariableNames', {'DisplayText'});
        end
    end
end
end

function T = comparisonToTable(cmp)
% Robustly convert compare(lme0,lme1) output to a writable table.
try
    T = table();
    T.Model   = ["model0"; "model1"];
    T.DF      = cmp.DF(:);
    T.AIC     = cmp.AIC(:);
    T.BIC     = cmp.BIC(:);
    T.LogLik  = cmp.LogLik(:);
    T.LRStat  = cmp.LRStat(:);
    T.deltaDF = cmp.deltaDF(:);
    T.pValue  = cmp.pValue(:);
catch
    T = table(string(evalc('disp(cmp)')), 'VariableNames', {'DisplayText'});
end
end

function R = makeModelSummaryRow(condName, modelName, lme)
R = table();
R.condition = string(condName);
R.model = string(modelName);
R.AIC = lme.ModelCriterion.AIC;
R.BIC = lme.ModelCriterion.BIC;
R.LogLikelihood = lme.LogLikelihood;
R.N = lme.NumObservations;
C = coefficientsToTable(lme.Coefficients);
% Store fixed effect rows as display text as a robust compact summary.
R.FixedEffects = string(strjoin(splitlines(strtrim(evalc('disp(C)'))), ' | '));
end

function [hFig, binCenters_plot, med_plot, p25_plot, p75_plot, n_plot] = make_binned_SI_accuracy_figure(T, binWidth)
SI_min = floor(min(T.SI));
SI_max = ceil(max(T.SI));
SI_edges = SI_min:binWidth:SI_max;
binCenters = SI_edges(1:end-1) + binWidth/2;
SI_bin = discretize(T.SI, SI_edges);
nBins = numel(binCenters);
med = nan(nBins,1); p25 = nan(nBins,1); p75 = nan(nBins,1); n = nan(nBins,1);
for b = 1:nBins
    idx = (SI_bin == b);
    if any(idx)
        vals = T.distance_mm(idx);
        med(b) = median(vals);
        p25(b) = prctile(vals,25);
        p75(b) = prctile(vals,75);
        n(b)   = sum(idx);
    end
end
valid = ~isnan(med);
binCenters_plot = binCenters(valid);
med_plot = med(valid); p25_plot = p25(valid); p75_plot = p75(valid); n_plot = n(valid);
hFig = figure('Color','w','ToolBar','none','MenuBar','none'); hold on;
fill([binCenters_plot fliplr(binCenters_plot)], [p25_plot' fliplr(p75_plot')], ...
    [0.5 0.5 0.5], 'FaceAlpha', 0.30, 'EdgeColor','none');
plot(binCenters_plot, med_plot, '-ok', 'LineWidth', 2, 'MarkerSize', 6);
xlabel('Spatial Information (SI)', 'FontSize', 16);
ylabel('Accuracy (Euclidean error, mm)', 'FontSize', 16);
set(gca, 'FontSize', 14, 'LineWidth', 1.2); box on;
pad = binWidth;
xlim([min(binCenters_plot)-pad, max(binCenters_plot)+pad]);
hold off;
end

function hFig = make_binned_visibility_figure(Tframe)
x = Tframe.n_kp;
y = Tframe.frame_median_mm;
valid = ~isnan(x) & ~isnan(y);
x = x(valid); y = y(valid);
bins = sort(unique(x));
medY = nan(size(bins)); p25Y = nan(size(bins)); p75Y = nan(size(bins));
for i = 1:numel(bins)
    yi = y(x == bins(i));
    medY(i) = median(yi);
    p25Y(i) = prctile(yi,25);
    p75Y(i) = prctile(yi,75);
end
hFig = figure('Color','w','ToolBar','none','MenuBar','none'); hold on;
fill([bins; flipud(bins)], [p25Y; flipud(p75Y)], [0.8 0.8 0.8], ...
    'EdgeColor','none', 'FaceAlpha',0.6);
plot(bins, medY, '-ok', 'LineWidth', 2);
xlabel('Number of detected keypoints per frame','FontSize',16);
ylabel('Frame-level median accuracy (mm)','FontSize',16);
set(gca,'Box','off','TickDir','out','FontSize',16);
xlim([min(bins)-0.5, max(bins)+0.5]);
hold off;
end
