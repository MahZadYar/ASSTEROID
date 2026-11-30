function Y = rayPackFrames(X1, X2)
%rayPackFrames Stack Pump (t=1) and Stokes (t=2) [C x B] frames into [C x B x 2] 'CBT'.
%   Used by the weight-shared 11-mode atlas encoder in buildSurrogateNetwork("ray_tensor").
%   Defined as a standalone file so saved dlnetwork checkpoints serialize cleanly.

Y = dlarray(cat(3, stripdims(X1), stripdims(X2)), 'CBT');
end
