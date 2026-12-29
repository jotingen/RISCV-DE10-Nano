import argparse
import os
from pathlib import Path
import re
import shutil

from tool_env import setup_tool_path


LIBRARIES = ("altera_mf", "220model")
TOKENS = re.compile(
    r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\])*"|\\\S+'
    r'|\bmodule\s+([A-Za-z_][\w$]*)|\b(endmodule)\b',
    re.DOTALL,
)
DIRECTIVES = re.compile(
    r"^[ \t]*`(?:define|undef|timescale|include|default_nettype|resetall)\b"
    r"(?:[^\n]*\\\n)*[^\n]*\n?",
    re.MULTILINE,
)
LINT = ("CASEX", "COMBDLY", "INITIALDLY", "LITENDIAN",
        "MULTIDRIVEN", "UNOPTFLAT", "BLKANDNBLK")


def find_libraries(explicit):
    sim_lib = explicit or os.environ.get("QUARTUS_SIM_LIB")
    quartus_root = os.environ.get("QUARTUS_ROOTDIR")
    if sim_lib:
        candidates = [Path(sim_lib)]
    elif quartus_root:
        candidates = [Path(quartus_root) / "eda" / "sim_lib"]
    else:
        candidates = []
        if quartus := shutil.which("quartus_sh"):
            candidates.append(Path(quartus).resolve().parents[1] / "eda" / "sim_lib")
        if vsim := shutil.which("vsim"):
            candidates.append(Path(vsim).resolve().parents[1] / "intel" / "verilog" / "src")
    for candidate in candidates:
        if all((candidate / f"{name}.v").is_file() for name in LIBRARIES):
            return candidate
    searched = ", ".join(map(str, candidates)) or "no tool installations on PATH"
    raise ValueError(f"Intel simulation libraries not found ({searched}). "
                     "Set QUARTUS_SIM_LIB to the directory containing altera_mf.v and 220model.v.")


def modules(source):
    preamble = ""
    end = 0
    name = None
    for token in TOKENS.finditer(source):
        if token.group(1):
            if name is not None:
                raise ValueError(f"Missing endmodule for {name}")
            name, start = token.group(1), token.start()
            if end:
                preamble += "".join(DIRECTIVES.findall(source[end:start]))
            else:
                preamble = source[:start]
        elif token.group(2):
            if name is None:
                raise ValueError("Unexpected endmodule")
            end = token.end()
            yield name, preamble, source[start:end]
            name = None
    if name is not None:
        raise ValueError(f"Missing endmodule for {name}")


def adapt_module(name, body):
    body = re.sub(r"\btri[01]\b", "logic", body)
    body = re.sub(r"\bbuf\s*\(\s*(\w+)\s*,\s*(\w+)\s*\);", r"assign \1 = \2;", body)
    body = re.sub(r"\b1'b[xz]\b", "1'b0", body)
    if name == "altsyncram_body":
        body = re.sub(r"(?m)^([ \t]*)(i_good_to_write_[ab]2 = i_good_to_write_[^\n]*)",
                      r"\1// \2", body)
        body = re.sub(r"(?m)^([^\n]*Address pointed at[^\n]*)\n([^\n]*)",
                      r"// \1\n// \2", body)
        body = body.removesuffix("endmodule") + (
            'initial assert (family_hardcopyii != 1) else begin\n'
            '  $error("Hardcopy II not supported");\n'
            'end\nendmodule'
        )
    return body


def prepare(source, output):
    content = source.read_text(encoding="latin-1")
    split = list(modules(content))
    if not split or len({name for name, _, _ in split}) != len(split):
        raise ValueError(f"Missing or duplicate modules in {source}")
    output.mkdir(parents=True, exist_ok=True)
    lint = "".join(f"/* verilator lint_off {rule} */\n" for rule in LINT)
    for name, preamble, body in split:
        (output / f"{name}.v").write_text(
            preamble + lint + adapt_module(name, body) + "\n", encoding="latin-1"
        )


def main():
    parser = argparse.ArgumentParser(description="Prepare Intel Verilog models for Verilator.")
    parser.add_argument("--sim-lib", help="Directory holding the Intel simulation library sources")
    parser.add_argument("--output", type=Path, default=Path("build"))
    args = parser.parse_args()
    try:
        src = find_libraries(args.sim_lib)
        for name in LIBRARIES:
            prepare(src / f"{name}.v", args.output / name)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    print(f"Prepared Intel models from {src} in {args.output}")


if __name__ == "__main__":
    setup_tool_path()
    main()
