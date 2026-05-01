function SI_set = compute_SI_frameset(frameLeft, frameMiddle, frameRight)
% compute_SI_frameset Compute Spatial Information (SI) for a synchronized
% three-camera frame set.
%
% SI is computed per camera frame using Sobel luminance gradients and then
% averaged across the left, middle, and right views.

SI_left   = compute_SI_frame(frameLeft);
SI_middle = compute_SI_frame(frameMiddle);
SI_right  = compute_SI_frame(frameRight);

SI_set = mean([SI_left, SI_middle, SI_right], 'omitnan');
end

function SI = compute_SI_frame(frame)
% compute_SI_frame Compute Spatial Information for one image.
% The image is converted to grayscale/luminance, Sobel gradients are
% computed, and SI is the standard deviation of the gradient magnitude.

if ndims(frame) == 3
    frameGray = rgb2gray(frame);
else
    frameGray = frame;
end

frameGray = im2double(frameGray);

sobelX = fspecial('sobel');
sobelY = sobelX';

Gx = imfilter(frameGray, sobelX, 'replicate', 'conv');
Gy = imfilter(frameGray, sobelY, 'replicate', 'conv');
Gmag = sqrt(Gx.^2 + Gy.^2);

SI = std(Gmag(:), 'omitnan');
end
