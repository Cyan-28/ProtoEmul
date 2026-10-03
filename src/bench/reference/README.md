# Area comparison reference

`pe_seq_before_loop.v` is the exact pre-loop sequencer, SHA-256
`c54143d28ac156698ea4a4aa6390aa8fe0169459f2aad364102155a72dd477ee`.
It is an immutable measurement input for `run-seq-loop-area.ps1`, not a production
source. It deliberately uses the same module name so the runner can substitute it
in the otherwise identical source set. It is excluded from `programmable-proto.f`;
do not compile it together with the current sequencer.
