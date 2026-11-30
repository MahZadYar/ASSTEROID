function Y = rayUnpackPump(X)
%rayUnpackPump Extract the stationary Pump frame (t=1) from 'CBT'/'CTB' to [C x B] 'CB'.
%   Defined as a standalone file so saved dlnetwork checkpoints serialize cleanly.

raw = stripdims(X);
if finddim(X, 'T') == 2
    Y = dlarray(reshape(raw(:, 1, :), size(raw, 1), []), 'CB');
else
    Y = dlarray(reshape(raw(:, :, 1), size(raw, 1), []), 'CB');
end
end
