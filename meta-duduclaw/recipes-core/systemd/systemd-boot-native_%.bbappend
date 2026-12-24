# A BusyBox initrd does not extend PCR 11 with enter-initrd.
FILESEXTRAPATHS:prepend := "${THISDIR}/files:"
SRC_URI:append = "${@' file://ukify-allow-unextended-pcr-phase.patch' if d.getVar('DUDUCLAW_TPM_ENABLE') == '1' else ''}"

inherit python3native

addtask install after do_prepare_recipe_sysroot

do_install:append() {
    if [ "${DUDUCLAW_TPM_ENABLE}" = 1 ]; then
        ${PYTHON} - "${D}${bindir}/ukify" <<'PYTHON_EOF'
import argparse
import ast
from pathlib import Path
import re
import sys

source = Path(sys.argv[1]).read_text()
tree = ast.parse(source)
parser = next(node for node in tree.body if isinstance(node, ast.FunctionDef)
              and node.name == "parse_phase_paths")
phases = next(node for node in tree.body if isinstance(node, ast.Assign)
              and any(isinstance(target, ast.Name) and target.id == "KNOWN_PHASES"
                      for target in node.targets))
namespace = {"re": re, "argparse": argparse}
exec(compile(ast.Module(body=[phases, parser], type_ignores=[]), sys.argv[1], "exec"), namespace)
assert namespace["parse_phase_paths"](":") == [":"]
PYTHON_EOF
    fi
}
