"""Generate the DE10NanoLines Quartus project from a line-capable sv-riscv checkout."""

import argparse
from pathlib import Path
import re


BOARD = Path(__file__).resolve().parents[1] / "hw" / "boards" / "de10nano"
LINE_DEFINE = "SV_RISCV_FETCH_LINES"


def core_sources(core):
    project = core.resolve() / "dv" / "sim" / "riscv.prj"
    sources = [f'"{(project.parent / parts[2]).resolve().as_posix()}"'
               for line in project.read_text().splitlines()
               if len(parts := line.split()) == 3 and parts[0] == "sv"
               and parts[2].startswith("../../rtl/") and Path(parts[2]).name != "wishbone_pkg.svh"]
    if not sources:
        raise ValueError(f"no core sources found in {project}")
    return sources


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--core-root", required=True, type=Path)
    args = parser.parse_args()
    directory = BOARD / "quartus"
    try:
        qsf = (directory / "DE10Nano.qsf").read_text()
        assignments = [f"set_global_assignment -name SYSTEMVERILOG_FILE {path}"
                       for path in core_sources(args.core_root)]
        assignments.append(f'set_global_assignment -name VERILOG_MACRO "{LINE_DEFINE}=1"')
        qsf, replaced = re.subn(r"(?m)(^set_global_assignment -name SYSTEMVERILOG_FILE "
                               r"\.\./\.\./\.\./\.\./third_party/sv-riscv/rtl/[^\n]+\n)+",
                               "\n".join(assignments) + "\n", qsf)
        if replaced != 1 or "PROJECT_OUTPUT_DIRECTORY output/quartus\n" not in qsf:
            raise ValueError("unexpected source list or output directory in DE10Nano.qsf")
        qsf = qsf.replace("PROJECT_OUTPUT_DIRECTORY output/quartus\n",
                          "PROJECT_OUTPUT_DIRECTORY output/quartus-lines\n")
        # Keep the project beside DE10Nano so paths inside the board's IP still resolve.
        (directory / "DE10NanoLines.qsf").write_text(qsf)
        project = directory / "DE10NanoLines.qpf"
        project.write_text('PROJECT_REVISION = "DE10NanoLines"\n')
    except (OSError, ValueError) as error:
        parser.exit(1, f"Cannot prepare line-fetch project: {error}\n")
    print(project)


if __name__ == "__main__":
    main()
