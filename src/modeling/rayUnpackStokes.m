function Y = rayUnpackStokes(X)
%rayUnpackStokes Extract the co-moving Scattering frame (t=2) from 'CBT'/'CTB' to [C x B] 'CB'.
%   Defined as a standalone file so saved dlnetwork checkpoints serialize cleanly.

raw = stripdims(X);
if finddim(X, 'T') == 2
    Y = dlarray(reshape(raw(:, 2, :), size(raw, 1), []), 'CB');
else
    Y = dlarray(reshape(raw(:, :, 2), size(raw, 1), []), 'CB');
end
end
