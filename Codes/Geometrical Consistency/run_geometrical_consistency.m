% Outputs:
% (1) Segment-level sample-to-sample variation (PRIMARY): RMS-s2s of segment length changes
%     ΔL_t = L_t - L_{t-1}, computed ONLY for consecutive valid frames.
%     Primary summary is CHILD-LEVEL:
%       - For each child × segment × condition: pool ΔL across configs (1..5), compute RMS-s2s
%       - Then summarize across children using median + IQR (Nchildren)
%     We also compute a pooled-by-delta RMS (across all children×configs) as a reference.
%
% (2) Absolute segment lengths per child:
%     For each child × segment: summarize within each config (median),
%     then summarize ACROSS configs using median + IQR (configs as technical repeats).
%     One figure per condition.
%
% Notes:
% - configs are treated as technical repeats.
% - Segment lengths are same as in data3D (in this case mm).
% - Consecutive valid frames means: both frames have valid A and B keypoints after confidence filtering.

clear; clc; close all;

%% ===================== SETTINGS =====================
configs = 1:5;

cond_suffix  = {'no_PT','PT'};
cond_pretty  = {'Without pretraining','With pretraining'};
legend_names = {'Without Pretrain','With Pretrain'};

children = {'Child_1','Child_2','Child_3','Child_4'}; % absolute segment use this one (due to framerate error, see paper)
%children = {'Child_1','Child_2','Child_4'}; % RMS s2s use this one (due to framerate error, see paper)


confidence_cutoff = 0.5;
min_valid_frames  = 20;   % minimum number of valid segment samples to consider a config
min_valid_deltas  = 10;   % minimum number of consecutive ΔL samples to compute RMS-s2s

segments = { ...
    'EyesWidth',  'Eye_L','Eye_R',          'Eye width'; ...
    'UpperArm-R', 'Shoulder_R','Elbow_R',   'Right upper arm'; ...
    'UpperArm-L', 'Shoulder_L','Elbow_L',   'Left upper arm'; ...
    'Forearm-R',  'Elbow_R','Wrist_R',      'Right forearm'; ...
    'Forearm-L',  'Elbow_L','Wrist_L',      'Left forearm'; ...
    'HipWidth',   'Hip_L','Hip_R',          'Hip width'; ...
    'Thigh-R',    'Hip_R','Knee_R',         'Right thigh'; ...
    'Thigh-L',    'Hip_L','Knee_L',         'Left thigh'; ...
    'Shank-R',    'Knee_R','Ankle_R',       'Right shin'; ...
    'Shank-L',    'Knee_L','Ankle_L',       'Left shin';  ...
    };

% Plot styling
font_axes = 16;
font_lab  = 18;
gray_shades_cond  = [0.75, 0.35]; % noPT -> PT
gray_levels_child = linspace(0.80, 0.35, numel(children));

%% ---- Paths (relative) ----
thisDir = fileparts(mfilename('fullpath'));
projectRoot = char(java.io.File(fullfile(thisDir,'..','..')).getCanonicalPath()); % adjust if needed

base_data_dir = fullfile(projectRoot, 'Data', 'Geometrical Consistency');
out_dir       = fullfile(projectRoot, 'Output', 'Geometrical Consistency');
if ~exist(out_dir,'dir'); mkdir(out_dir); end

nCond  = numel(cond_suffix);
nCfg   = numel(configs);
nChild = numel(children);
nSeg   = size(segments,1);

seg_ids    = string(segments(:,1));
seg_labels = string(segments(:,4));

fprintf('\n=== Geo-consistency RMS-s2s (FULL) cfgs=%s ===\n', strjoin(string(configs),','));
fprintf('Base dir: %s\n', base_data_dir);
fprintf('Out dir : %s\n', out_dir);
fprintf('conf>=%.2f, min_valid_frames=%d, min_valid_deltas=%d\n\n', confidence_cutoff, min_valid_frames, min_valid_deltas);

%% ============================================================
% STEP 0: Read each CSV only once (cache data + index)
%% ============================================================

DATA = cell(nCond, nCfg, nChild);
IDX  = cell(nCond, nCfg, nChild);
HAS  = false(nCond, nCfg, nChild);

for ci = 1:nCond
    for cfi = 1:nCfg
        cfg = configs(cfi);
        folder_name = sprintf('%d_%s', cfg, cond_suffix{ci});
        cfg_folder  = fullfile(base_data_dir, folder_name);

        if ~exist(cfg_folder,'dir')
            warning('Missing config folder: %s', cfg_folder);
            continue;
        end

        for ch = 1:nChild
            child = children{ch};
            csv_file = fullfile(cfg_folder, child, 'data3D.csv');

            if ~isfile(csv_file)
                continue;
            end

            try
                [data, idx] = readData3D_withIndex(csv_file);
                DATA{ci,cfi,ch} = data;
                IDX{ci,cfi,ch}  = idx;
                HAS(ci,cfi,ch)  = true;
            catch ME
                warning('Failed to read %s (%s)', csv_file, ME.message);
            end
        end
    end
end

%% ============================================================
% PART A: Segment-level sample-to-sample variation (ΔL) and RMS-s2s
% Primary reporting: CHILD-LEVEL RMS-s2s (median + IQR across children)
% Reference: pooled RMS across all deltas (children×configs)
%% ============================================================

% Storage:
% - pooled signed deltas across ALL (child×config) for each condition×segment
dL_pool_signed = cell(nCond, nSeg);
% - child-level signed deltas pooled across configs: cell{cond,seg}{child} = vector
dL_child_signed = cell(nCond, nSeg);

for ci = 1:nCond
    for s = 1:nSeg
        dL_pool_signed{ci,s} = [];
        dL_child_signed{ci,s} = cell(nChild,1);
        for ch = 1:nChild
            dL_child_signed{ci,s}{ch} = [];
        end
    end
end

% Track child contributors per segment/condition (unique children that pass thresholds)
child_contrib = cell(nCond, nSeg);
for ci = 1:nCond
    for s = 1:nSeg
        child_contrib{ci,s} = strings(0,1);
    end
end

for ci = 1:nCond
    fprintf('\n[%s] computing ΔL and RMS-s2s inputs...\n', cond_pretty{ci});

    for ch = 1:nChild
        child = children{ch};

        for s = 1:nSeg
            kpA = segments{s,2}; kpB = segments{s,3};
            fA  = matlab.lang.makeValidName(kpA);
            fB  = matlab.lang.makeValidName(kpB);

            pooled_dL_thisChild = []; % signed ΔL pooled across configs for THIS child×segment

            for cfi = 1:nCfg
                if ~HAS(ci,cfi,ch), continue; end

                data = DATA{ci,cfi,ch};
                idx  = IDX{ci,cfi,ch};

                if ~isfield(idx,fA) || ~isfield(idx,fB)
                    continue;
                end

                % Segment length per frame + valid row indices
                [L, validIdx] = segmentLengthOverFrames_withIdx(data, idx, fA, fB, confidence_cutoff);

                if numel(L) < min_valid_frames
                    continue;
                end

                % ΔL only for consecutive valid frames
                % validIdx are row indices in original table where segment length exists
                isConsec = diff(validIdx) == 1;
                if ~any(isConsec)
                    continue;
                end

                dL_signed = diff(L);              % successive diffs over valid samples
                dL_signed = dL_signed(isConsec);  % keep only consecutive-in-original-time diffs
                dL_signed = dL_signed(~isnan(dL_signed));

                if numel(dL_signed) < min_valid_deltas
                    continue;
                end

                % Reference pooled distribution (across children×configs)
                dL_pool_signed{ci,s} = [dL_pool_signed{ci,s}; dL_signed];

                % Child-level pooling across configs
                pooled_dL_thisChild = [pooled_dL_thisChild; dL_signed]; 
            end

            pooled_dL_thisChild = pooled_dL_thisChild(~isnan(pooled_dL_thisChild));
            if numel(pooled_dL_thisChild) >= min_valid_deltas
                dL_child_signed{ci,s}{ch} = pooled_dL_thisChild;

                % track unique child contributor
                if ~any(child_contrib{ci,s} == string(child))
                    child_contrib{ci,s}(end+1,1) = string(child); 
                end
            end
        end
    end
end

% ---- Summaries ----
% Pooled RMS (reference)
RMS_pool = NaN(nCond, nSeg);
Ndeltas  = NaN(nCond, nSeg);

% Child-level RMS distribution (primary)
RMS_child_med = NaN(nCond, nSeg);
RMS_child_p25 = NaN(nCond, nSeg);
RMS_child_p75 = NaN(nCond, nSeg);
Nchild_used   = NaN(nCond, nSeg);

for ci = 1:nCond
    for s = 1:nSeg

        v = dL_pool_signed{ci,s};
        v = v(~isnan(v));
        if ~isempty(v)
            RMS_pool(ci,s) = sqrt(mean(v.^2));
            Ndeltas(ci,s)  = numel(v);
        end

        childRMS = NaN(nChild,1);
        for ch = 1:nChild
            vc = dL_child_signed{ci,s}{ch};
            vc = vc(~isnan(vc));
            if numel(vc) >= min_valid_deltas
                childRMS(ch) = sqrt(mean(vc.^2));
            end
        end
        childRMS = childRMS(~isnan(childRMS));
        if ~isempty(childRMS)
            RMS_child_med(ci,s) = median(childRMS);
            RMS_child_p25(ci,s) = prctile(childRMS,25);
            RMS_child_p75(ci,s) = prctile(childRMS,75);
            Nchild_used(ci,s)   = numel(childRMS);
        end
    end
end

% Unique child contributors (by thresholds)
nChild_contrib = zeros(nCond, nSeg);
for ci = 1:nCond
    for s = 1:nSeg
        nChild_contrib(ci,s) = numel(child_contrib{ci,s});
    end
end

% Sort segments by PT child-level RMS (primary sorting)
[~, sort_idx] = sort(RMS_child_med(2,:), 'ascend');

seg_ids_s    = seg_ids(sort_idx);
seg_labels_s = seg_labels(sort_idx);

RMS_pool_s       = RMS_pool(:,sort_idx);
Ndeltas_s        = Ndeltas(:,sort_idx);
RMS_child_med_s  = RMS_child_med(:,sort_idx);
RMS_child_p25_s  = RMS_child_p25(:,sort_idx);
RMS_child_p75_s  = RMS_child_p75(:,sort_idx);
Nchild_used_s    = Nchild_used(:,sort_idx);
nChild_contrib_s = nChild_contrib(:,sort_idx);

%% ---- Save summary CSV (RMS-s2s) ----
T_RMS = table();
T_RMS.segment_id    = seg_ids_s(:);
T_RMS.segment_label = seg_labels_s(:);

% Primary (child-level; report in paper)
T_RMS.noPT_childRMS_median = RMS_child_med_s(1,:)';
T_RMS.noPT_childRMS_p25    = RMS_child_p25_s(1,:)';
T_RMS.noPT_childRMS_p75    = RMS_child_p75_s(1,:)';
T_RMS.noPT_Nchildren       = Nchild_used_s(1,:)';

T_RMS.PT_childRMS_median   = RMS_child_med_s(2,:)';
T_RMS.PT_childRMS_p25      = RMS_child_p25_s(2,:)';
T_RMS.PT_childRMS_p75      = RMS_child_p75_s(2,:)';
T_RMS.PT_Nchildren         = Nchild_used_s(2,:)';

% Reference (pooled across deltas; nice sanity)
T_RMS.noPT_RMSs2s_pooled = RMS_pool_s(1,:)';
T_RMS.noPT_Ndeltas       = Ndeltas_s(1,:)';
T_RMS.noPT_childContrib  = nChild_contrib_s(1,:)';

T_RMS.PT_RMSs2s_pooled   = RMS_pool_s(2,:)';
T_RMS.PT_Ndeltas         = Ndeltas_s(2,:)';
T_RMS.PT_childContrib    = nChild_contrib_s(2,:)';

out_csv_rms = fullfile(out_dir, 'GeoConsistency_RMSs2s_CHILDprimaryplusPooled_cfg1to5_noPT_vs_PT.csv');
writetable(T_RMS, out_csv_rms);
fprintf('\nSaved RMS-s2s summary table: %s\n', out_csv_rms);

%% ---- FIGURE A (PRIMARY): child-level RMS-s2s median + IQR across children ----
hFigRMS = figure('Color','w','Position',[100 100 1400 520]);
set(hFigRMS, 'ToolBar','none'); set(hFigRMS, 'MenuBar','none');

b = bar(RMS_child_med_s','grouped'); hold on;

ngroups = nSeg;
nbars   = nCond;
groupwidth = min(0.8, nbars/(nbars + 1.5));

for i = 1:nbars
    b(i).FaceColor = [gray_shades_cond(i) gray_shades_cond(i) gray_shades_cond(i)];
    b(i).EdgeColor = 'k';
    b(i).LineWidth = 1;
    b(i).BarWidth  = 0.9;
end

for i = 1:nbars
    x = (1:ngroups) - groupwidth/2 + (2*i-1)*groupwidth/(2*nbars);
    medv = RMS_child_med_s(i,:)';
    err_low  = medv - RMS_child_p25_s(i,:)';
    err_high = RMS_child_p75_s(i,:)' - medv;
    errorbar(x, medv, err_low, err_high, 'k.', 'LineWidth', 1.2, 'CapSize', 10);
end

xticks(1:ngroups);
xticklabels(seg_labels_s);
xtickangle(35);
set(gca,'FontSize',font_axes);

xlabel('Segment', 'FontSize', font_lab);
ylabel('RMS-s2s of segment length (mm)', 'FontSize', font_lab);
legend(legend_names, 'Location','northeast', 'FontSize', font_axes);
grid on; box on;
set(gca,'LooseInset',get(gca,'TightInset'));

out_fig_rms = fullfile(out_dir, 'Figure_GeoConsistency_RMSs2s_CHILDprimary_cfg1to5_noPT_vs_PT.pdf');
exportgraphics(hFigRMS, out_fig_rms, 'ContentType','vector');
fprintf('Saved figure (PRIMARY RMS-s2s): %s\n', out_fig_rms);


%% ============================================================
% PART B: Absolute segment lengths per child (across-config summary)
%% ============================================================
hFigLen = figure('Color','w','Position',[100 100 1600 900]);
t = tiledlayout(nCond,1,'TileSpacing','compact','Padding','compact');

legend_handles = [];
legend_labels = {'Toddler 1', 'Toddler 2', 'Toddler 3', 'Toddler 4'};
ax_all = gobjects(nCond,1);

for ci = 1:nCond
    fprintf('\n[%s] computing absolute lengths per child (config-summary then across-config summary)...\n', cond_pretty{ci});

    % config-level medians for each child×segment
    L_cfg_med = NaN(nChild, nSeg, nCfg);

    for ch = 1:nChild
        for s = 1:nSeg
            kpA = segments{s,2}; kpB = segments{s,3};
            fA  = matlab.lang.makeValidName(kpA);
            fB  = matlab.lang.makeValidName(kpB);

            for cfi = 1:nCfg
                if ~HAS(ci,cfi,ch), continue; end

                data = DATA{ci,cfi,ch};
                idx  = IDX{ci,cfi,ch};

                if ~isfield(idx,fA) || ~isfield(idx,fB)
                    continue;
                end

                [L, ~] = segmentLengthOverFrames_withIdx(data, idx, fA, fB, confidence_cutoff);
                if numel(L) < min_valid_frames, continue; end

                L = L(~isnan(L));
                if isempty(L), continue; end

                L_cfg_med(ch,s,cfi) = median(L);
            end
        end
    end

    % summarize ACROSS configs (median + IQR across config-medians)
    L_med = NaN(nChild, nSeg);
    L_p25 = NaN(nChild, nSeg);
    L_p75 = NaN(nChild, nSeg);
    L_Ncfg= NaN(nChild, nSeg);

    for ch = 1:nChild
        for s = 1:nSeg
            vals = squeeze(L_cfg_med(ch,s,:));
            vals = vals(~isnan(vals));
            if isempty(vals), continue; end

            L_med(ch,s)  = median(vals);
            L_p25(ch,s)  = prctile(vals,25);
            L_p75(ch,s)  = prctile(vals,75);
            L_Ncfg(ch,s) = numel(vals);
        end
    end

    % Save per-condition table
    Tlen = table();
    Tlen.segment = seg_labels(:);

    for ch = 1:nChild
        cname = matlab.lang.makeValidName(children{ch});
        Tlen.([cname '_median_mm']) = L_med(ch,:)';
        Tlen.([cname '_p25_mm'])    = L_p25(ch,:)';
        Tlen.([cname '_p75_mm'])    = L_p75(ch,:)';
        Tlen.([cname '_Ncfg'])      = L_Ncfg(ch,:)';
    end

    out_csv_len = fullfile(out_dir, sprintf('AbsoluteSegmentLengths_ACROSSconfigsSummary_cfg1to5_%s.csv', cond_suffix{ci}));
    writetable(Tlen, out_csv_len);
    fprintf('Saved table (lengths across configs): %s\n', out_csv_len);
    
    ax = nexttile;
    ax_all(ci) = ax;
    bL = bar(L_med','grouped');
    hold(ax, 'on');
    
    ngroupsL = nSeg;
    nbarsL   = nChild;
    groupwidthL = min(0.85, nbarsL/(nbarsL + 1.5));
    
    for i = 1:nChild
        bL(i).FaceColor = repmat(gray_levels_child(i), 1, 3);
        bL(i).EdgeColor = 'k';
        bL(i).LineWidth = 1;
        bL(i).BarWidth  = 0.9;
    end
    
    for i = 1:nbarsL
        x = (1:ngroupsL) - groupwidthL/2 + (2*i-1)*groupwidthL/(2*nbarsL);
        y = L_med(i,:)';
        err_low  = y - L_p25(i,:)';
        err_high = L_p75(i,:)' - y;
        errorbar(ax, x, y, err_low, err_high, 'k.', 'LineWidth', 1.2, 'CapSize', 10);
    end
    
    xticks(ax, 1:nSeg);
    if ci == nCond
        xticks(ax, 1:nSeg);
        xticklabels(ax, seg_labels);
        xtickangle(ax, 35);
        xlabel(ax, 'Segment', 'FontSize', font_lab);
    else
        xticks(ax, 1:nSeg);
        xticklabels(ax, []);
    end

    set(ax, 'FontSize', font_axes);
    ylabel(ax, 'Segment length (mm)', 'FontSize', font_lab);
    grid(ax, 'on');
    box(ax, 'on');
    title(ax, cond_pretty{ci}, 'FontSize', font_lab);

    if isempty(legend_handles)
        legend_handles = bL;
    end
end

lgd = legend(ax_all(1), legend_handles, legend_labels, ...
    'Location', 'eastoutside', 'FontSize', 12);

out_fig_len = fullfile(out_dir, 'Figure_AbsoluteSegmentLengths_PerChild_ACROSSconfigsSummary_cfg1to5_noPT_vs_PT.pdf');
exportgraphics(hFigLen, out_fig_len, 'ContentType', 'vector');
fprintf('Saved combined figure (lengths across configs): %s\n', out_fig_len);

fprintf('\nAll done.\n');

%% ============================================================
% ADD-ON: Table
% Creates left-right limb symmetry summary:
% Upper arm, Forearm, Thigh, Shank
% Columns: R median (mm), L median (mm), Δ (R-L) median(IQR), Rel asymmetry % median(IQR)
%% ============================================================

% ---- Settings ----
in_dir  = out_dir; % same as your script output folder
files = { ...
    fullfile(in_dir, 'AbsoluteSegmentLengths_ACROSSconfigsSummary_cfg1to5_no_PT.csv'), 'noPT'; ...
    fullfile(in_dir, 'AbsoluteSegmentLengths_ACROSSconfigsSummary_cfg1to5_PT.csv'),    'PT' ...
};

% Segments to compare (must match your 'segment' labels in the CSV)
pairs = { ...
    'Upper arm', 'Right upper arm', 'Left upper arm'; ...
    'Forearm',   'Right forearm',   'Left forearm'; ...
    'Thigh',     'Right thigh',     'Left thigh'; ...
    'Shank',     'Right shin',      'Left shin' ...
};

child_cols = cellfun(@matlab.lang.makeValidName, children, 'UniformOutput', false);

% Helper for median + IQR formatting
fmt_med_iqr = @(x) sprintf('%.2f (%.2f–%.2f)', median(x,'omitnan'), prctile(x,25), prctile(x,75));

for fi = 1:size(files,1)
    in_csv = files{fi,1};
    tag    = files{fi,2};

    if ~isfile(in_csv)
        warning('Missing input CSV: %s', in_csv);
        continue;
    end

    T = readtable(in_csv);

    % Identify the segment name column
    % In your saved table it's 'segment' (string) but sometimes readtable makes it cellstr.
    segCol = T.segment;
    if iscell(segCol), segCol = string(segCol); end

    % Storage per row (pair)
    out = table();
    out.SegmentPair = string(pairs(:,1));

    % Right/Left medians (across children) + childwise deltas
    R_med_over_children = strings(size(pairs,1),1);
    L_med_over_children = strings(size(pairs,1),1);
    Delta_med_iqr       = strings(size(pairs,1),1);
    Asym_med_iqr        = strings(size(pairs,1),1);
    N_children_used     = NaN(size(pairs,1),1);

    for p = 1:size(pairs,1)
        segR = pairs{p,2};
        segL = pairs{p,3};

        iR = find(segCol == segR, 1);
        iL = find(segCol == segL, 1);

        if isempty(iR) || isempty(iL)
            warning('Could not find segment rows: %s / %s in %s', segR, segL, in_csv);
            continue;
        end

        % Collect per-child medians (already config-summarized) for R and L
        R = NaN(numel(children),1);
        L = NaN(numel(children),1);

        for ch = 1:numel(children)
            cname = child_cols{ch};

            colR = sprintf('%s_median_mm', cname);
            if ismember(colR, T.Properties.VariableNames)
                R(ch) = T.(colR)(iR);
            end

            colL = sprintf('%s_median_mm', cname);
            if ismember(colL, T.Properties.VariableNames)
                L(ch) = T.(colL)(iL);
            end
        end

        % Keep only children with both sides present
        ok = ~isnan(R) & ~isnan(L);
        R  = R(ok);
        L  = L(ok);

        N_children_used(p) = numel(R);
        if isempty(R)
            continue;
        end

        % Childwise metrics
        d  = R - L;                                   % signed offset
        ra = abs(d) ./ ((R + L)/2) * 100;             % relative asymmetry (%)

        % Summaries
        R_med_over_children(p) = fmt_med_iqr(R);
        L_med_over_children(p) = fmt_med_iqr(L);
        Delta_med_iqr(p)       = fmt_med_iqr(d);
        Asym_med_iqr(p)        = fmt_med_iqr(ra);
    end

    out.Right_median_mm__med_IQR = R_med_over_children;
    out.Left_median_mm__med_IQR  = L_med_over_children;
    out.Delta_RminusL_mm__med_IQR= Delta_med_iqr;
    out.RelAsymmetry_pct__med_IQR= Asym_med_iqr;
    out.Nchildren                = N_children_used;

    % Save
    out_csv = fullfile(in_dir, sprintf('Table_Fig3_LR_Symmetry_OptionA_%s.csv', tag));
    writetable(out, out_csv);
    fprintf('Saved Option A symmetry table (%s): %s\n', tag, out_csv);
end

% Optional: combine noPT + PT into one wide table (nice for supplement)
try
    T_noPT = readtable(fullfile(in_dir,'Table_Fig3_LR_Symmetry_OptionA_noPT.csv'));
    T_PT   = readtable(fullfile(in_dir,'Table_Fig3_LR_Symmetry_OptionA_PT.csv'));

    T_comb = table();
    T_comb.SegmentPair = T_noPT.SegmentPair;

    T_comb.noPT_Right_median_mm__med_IQR = T_noPT.Right_median_mm__med_IQR;
    T_comb.noPT_Left_median_mm__med_IQR  = T_noPT.Left_median_mm__med_IQR;
    T_comb.noPT_Delta_RminusL_mm__med_IQR= T_noPT.Delta_RminusL_mm__med_IQR;
    T_comb.noPT_RelAsymmetry_pct__med_IQR= T_noPT.RelAsymmetry_pct__med_IQR;
    T_comb.noPT_Nchildren                = T_noPT.Nchildren;

    T_comb.PT_Right_median_mm__med_IQR = T_PT.Right_median_mm__med_IQR;
    T_comb.PT_Left_median_mm__med_IQR  = T_PT.Left_median_mm__med_IQR;
    T_comb.PT_Delta_RminusL_mm__med_IQR= T_PT.Delta_RminusL_mm__med_IQR;
    T_comb.PT_RelAsymmetry_pct__med_IQR= T_PT.RelAsymmetry_pct__med_IQR;
    T_comb.PT_Nchildren                = T_PT.Nchildren;

    out_csv_comb = fullfile(in_dir, 'Table_Fig3_LR_Symmetry_OptionA_noPT_vs_PT.csv');
    writetable(T_comb, out_csv_comb);
    fprintf('Saved combined Option A table: %s\n', out_csv_comb);
catch ME
    warning('Could not create combined table: %s', ME.message);
end



%% ============================================================
% ADD-ON: Prepare long-format table for mixed model (RMS-s2s)
% Unit: child × segment × condition
%% ============================================================

T_long = table();
row = 1;

for ci = 1:nCond
    for s = 1:nSeg
        for ch = 1:nChild
            
            vc = dL_child_signed{ci,s}{ch};
            vc = vc(~isnan(vc));
            
            if numel(vc) >= min_valid_deltas
                RMS_val = sqrt(mean(vc.^2));
                
                T_long.child(row,1)     = string(children{ch});
                T_long.segment(row,1)   = string(seg_ids{s});
                T_long.condition(row,1) = string(cond_suffix{ci});
                T_long.RMS(row,1)       = RMS_val;
                
                row = row + 1;
            end
        end
    end
end

T_long.child     = categorical(T_long.child);
T_long.segment   = categorical(T_long.segment);
T_long.condition = categorical(T_long.condition);

out_csv_long = fullfile(out_dir,'GeoConsistency_RMSs2s_long_forLME.csv');
writetable(T_long, out_csv_long);

lme = fitlme(T_long, ...
    'RMS ~ condition + (1|child) + (1|segment)');

disp(lme)




%% ============================================================
% Helper functions
%% ============================================================

function [data, idx] = readData3D_withIndex(csv_file)
    C = readcell(csv_file);
    kp_row    = string(C(1,:));
    coord_row = string(C(2,:));
    data = cell2mat(C(3:end,:));

    if ~isempty(data) && all(isnan(data(1,:)))
        data(1,:) = [];
    end

    unique_kps = unique(kp_row, 'stable');
    idx = struct();

    for kpi = 1:numel(unique_kps)
        kp = unique_kps(kpi);
        if strlength(kp)==0 || kp=="missing", continue; end

        ix = find(kp_row==kp & lower(coord_row)=="x", 1);
        iy = find(kp_row==kp & lower(coord_row)=="y", 1);
        iz = find(kp_row==kp & lower(coord_row)=="z", 1);
        ic = find(kp_row==kp & lower(coord_row)=="confidence", 1);

        if isempty(ix) || isempty(iy) || isempty(iz) || isempty(ic)
            continue;
        end

        safe = matlab.lang.makeValidName(char(kp));
        idx.(safe).x = ix; idx.(safe).y = iy; idx.(safe).z = iz; idx.(safe).c = ic;
    end
end

function [L, validIdx] = segmentLengthOverFrames_withIdx(data, idx, fA, fB, conf_cut)
    % Returns:
    %   L        : segment length for each valid frame (vector)
    %   validIdx : row indices in the original data corresponding to each L sample
    Ax = data(:, idx.(fA).x); Ay = data(:, idx.(fA).y); Az = data(:, idx.(fA).z);
    Bx = data(:, idx.(fB).x); By = data(:, idx.(fB).y); Bz = data(:, idx.(fB).z);
    Ac = data(:, idx.(fA).c);
    Bc = data(:, idx.(fB).c);

    valid = Ac >= conf_cut & Bc >= conf_cut ...
        & ~isnan(Ax) & ~isnan(Ay) & ~isnan(Az) ...
        & ~isnan(Bx) & ~isnan(By) & ~isnan(Bz);

    validIdx = find(valid);

    d = sqrt((Ax(valid)-Bx(valid)).^2 + (Ay(valid)-By(valid)).^2 + (Az(valid)-Bz(valid)).^2);
    d = d(~isnan(d));

    % NOTE: d corresponds exactly to validIdx ordering because we use Ax(valid) etc.
    L = d;
end

