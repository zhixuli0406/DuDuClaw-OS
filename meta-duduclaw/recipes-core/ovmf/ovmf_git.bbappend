# EDK2 edk2-stable202511 gates OvmfPkg TPM 2.0 PEI/DXE drivers,
# EFI_TCG2_PROTOCOL, and PCR measurements on TPM2_ENABLE rather than
# OE-core's legacy TPM_ENABLE flag.
PACKAGECONFIG[tpm] = "-D TPM2_ENABLE=TRUE,-D TPM2_ENABLE=FALSE,,"
