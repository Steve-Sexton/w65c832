"""Compile Verilator models fast, for the runners that need many of them: one for each planted
defect. Two parts: the runtime of Verilator is the same for all models, so it is compiled one
time. All files of a model are compiled as one file.

  compile_model   a model with its own C++ main, with g++
  compile_bench   a testbench as it is, also with delays, with MSVC (the g++ here is too old for
                  delays). The program has the same arguments, output and $random numbers as
                  in vvp, and is 7 to 20 times faster. But a signal that nobody set is 0 in it,
                  not x. So use it for the designs with a defect, and let the design as it is
                  run in vvp

OSS_CAD or OSS_CAD_SUITE: folder of the OSS CAD Suite. VCVARS64: vcvars64.bat of MSVC.
"""
import glob
import hashlib
import os
import subprocess
import threading

TB = os.path.dirname(os.path.abspath(__file__))
OSS = os.environ.get("OSS_CAD") or os.environ.get("OSS_CAD_SUITE") or r"C:\oss-cad-suite"
VCVARS = os.environ.get("VCVARS64", r"C:\Program Files (x86)\Microsoft Visual Studio"
                        r"\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat")
KITS = r"C:\Program Files (x86)\Windows Kits\10"
VERILATOR = os.path.join(OSS, "share", "verilator")
INCLUDE = os.path.join(VERILATOR, "include")
MODEL = ["-DVERILATOR=1", "-DVL_TIME_CONTEXT", "-DVM_COVERAGE=0", "-DVM_SC=0", "-DVM_TRACE=0"]
_lock = threading.Lock()


def _runtime(names, suffix, folder, compile_one):
    """The objects of the runtime, in a folder. compile_one(source, object)"""
    objects = [os.path.join(folder, name + suffix) for name in names]
    with _lock:
        os.makedirs(folder, exist_ok=True)
        for name, target in zip(names, objects):
            if not os.path.exists(target):
                # Only a complete object gets the name that the next model looks for.
                part = os.path.join(folder, "part_" + name + suffix)
                compile_one(os.path.join(INCLUDE, name + ".cpp"), part)
                os.replace(part, target)
    return objects


def _one_file(out, main):
    """model.cpp: all files of the model."""
    names = sorted(os.path.basename(path) for path in glob.glob(os.path.join(out, "obj", "*.cpp")))
    with open(os.path.join(out, "model.cpp"), "w") as fp:
        fp.write("".join('#include "%s"\n' % name for name in [*main, *("obj/" + n for n in names)]))


def compile_model(tool, gxx, flags, out, main, exe, shared):
    """out: the folder of the model, with its Verilator files in obj/ and the C++ file main.
    tool(command, text): runs a command in out. shared: the objects that all models share go
    into a folder there."""
    flags = [*flags, "-Iobj", "-I" + INCLUDE, "-I" + os.path.join(INCLUDE, "vltstd")]
    key = hashlib.sha256(repr((gxx, flags)).encode()).hexdigest()[:8]
    objects = _runtime(("verilated", "verilated_dpi", "verilated_threads"), ".o", os.path.join(shared, "runtime_" + key),
                       lambda source, target: tool([gxx, *flags, "-c", source, "-o", target], os.path.basename(source)))
    _one_file(out, [main])
    tool([gxx, *flags, "-I.", "-c", "model.cpp", "-o", "model.o"], main)
    tool([gxx, "-static", "-o", exe, "model.o", *objects, "-lpthread", "-lpsapi", "-lbcrypt"], "link")


def _newest(*parts):
    found = sorted(glob.glob(os.path.join(*parts)))
    return found[-1] if found else ""


# vcvars64.bat needs up to 50 s of time. It sets these folders.
_MSVC = _newest(os.path.dirname(VCVARS), "..", "..", "Tools", "MSVC", "*")
_CL = os.path.join(_MSVC, "bin", "HostX64", "x64", "cl.exe")
_SDK, _LIB = _newest(KITS, "include", "10.*"), _newest(KITS, "lib", "10.*")


def has_msvc():
    return bool(_MSVC and _SDK and _LIB) and os.path.exists(_CL)


def _run(command, cwd, env):
    result = subprocess.run(command, cwd=cwd, env=env, capture_output=True, text=True, errors="replace")
    if result.returncode:
        raise RuntimeError("%s failed in %s\n%s" % (command[0], cwd, (result.stdout + result.stderr)[-3000:]))


def compile_bench(work, top, sources, flags, shared, main=None):
    """The testbench top as a program in the folder work. sources and flags are for Verilator.
    It looks for a source in the -I folders before the folder work. shared: as in compile_model.
    main: a C++ file that makes the clock, for a bench without delays."""
    _run([os.path.join(OSS, "bin", "verilator_bin.exe"), "--cc", *(["--no-timing"] if main else ["--main", "--timing"]),
          "-O3", "--x-assign", "0", "--x-initial", "0", "-Wno-fatal", "-Wno-lint", "-Wno-style", "-Wno-MULTIDRIVEN",
          *flags, "--top-module", top, "--Mdir", "obj", *sources], work,
         dict(os.environ, VERILATOR_ROOT=VERILATOR.replace("\\", "/")))
    env = dict(os.environ, INCLUDE=";".join([os.path.join(_MSVC, "include"), *(os.path.join(_SDK, x) for x in ("ucrt", "um", "shared"))]),
               LIB=";".join([os.path.join(_MSVC, "lib", "x64"), *(os.path.join(_LIB, x, "x64") for x in ("ucrt", "um"))]))
    cl = [_CL, "/nologo", "/std:c++20", "/O2", "/EHsc", "/bigobj", "/w", *MODEL, "/I" + INCLUDE,
          "/I" + os.path.join(INCLUDE, "vltstd"), "/Iobj", "/I."]
    objects = _runtime(("verilated", "verilated_timing", "verilated_threads"), ".obj", os.path.join(shared, "runtime_msvc"),
                       lambda source, target: _run([*cl, "/c", source, "/Fo" + target], work, env))
    # The files of the model include verilated.h, so the names of fast_random.h must come first.
    _one_file(work, [os.path.join(TB, "fast_random.h").replace("\\", "/"), *([main] if main else [])])
    _run([*cl, "model.cpp", *objects, "/Fe:" + top + ".exe", "psapi.lib", "bcrypt.lib"], work, env)
    return os.path.join(work, top + ".exe")
