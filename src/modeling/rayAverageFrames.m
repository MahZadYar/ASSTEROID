function Y = rayAverageFrames(X)
%rayAverageFrames Average Pump (t=1) and Stokes (t=2) frames [C x B x 2] -> [C x B] 'CB'.
%   Computes 0.5 * (psi(g_L) + psi(g_R)) for symmetric two-frequency base readouts.
%   Defined as a standalone file so saved dlnetwork checkpoints serialize cleanly.

raw = stripdims(X);
if finddim(X, 'T') == 2
    Y = dlarray(0.5 * (reshape(raw(:, 1, :), size(raw, 1), []) + reshape(raw(:, 2, :), size(raw, 1), [])), 'CB');
else
    Y = dlarray(0.5 * (reshape(raw(:, :, 1), size(raw, 1), []) + reshape(raw(:, :, 2), size(raw, 1), [])), 'CB');
end
end
