# Run from an extracted Lispect Windows kit on Windows x86-64.
param([switch]$RuntimeOnly, [switch]$SelfHost, [switch]$CompilerOnly)
$ErrorActionPreference = 'Stop'
if (Test-Path variable:PSNativeCommandUseErrorActionPreference) {
    $PSNativeCommandUseErrorActionPreference = $false
}
Push-Location $PSScriptRoot
try {
    function Assert-ProgramOutput([string]$Program, [string[]]$Arguments, [string]$Expected) {
        $output = & $Program @Arguments
        if ($LASTEXITCODE -ne 0 -or ($output -join '|') -cne $Expected) {
            throw "Unexpected result from $Program $Arguments (exit $LASTEXITCODE): $output"
        }
        Write-Host "PASS $Program $Arguments -> $Expected"
    }
    if (!$CompilerOnly) {
        Assert-ProgramOutput '.\Rosetta.exe' @('closures.arm64') '42'
        Assert-ProgramOutput '.\Rosetta.exe' @('script.arm64', '2') '2|1|Go!'
        Assert-ProgramOutput '.\Rosetta.exe' @('mix.arm64', '100003') '215712715143825'
        Assert-ProgramOutput '.\closures.exe' @() '42'
        Assert-ProgramOutput '.\Rosetta.exe' @('process.arm64') 'process ok'
    }
    Assert-ProgramOutput '.\lispect.exe' @('check', 'closures.lisp') 'typechecked'
    Assert-ProgramOutput '.\process.exe' @() 'process ok'
    $savedSolver = $env:LISPECT_Z3
    try {
        $env:LISPECT_Z3 = Join-Path $PSScriptRoot 'missing solver.exe'
        Assert-ProgramOutput '.\process.exe' @('probe') 'unknown'
        & .\lispect.exe verify verified.lisp 2>$null
        if ($LASTEXITCODE -eq 0) { throw 'verify accepted a missing solver' }
    } finally {
        $env:LISPECT_Z3 = $savedSolver
    }
    if ($RuntimeOnly) {
        Write-Host 'Lispect runtime checks passed.'
        return
    }
    Assert-ProgramOutput '.\process.exe' @('solver') 'solver ok'
    if (!$CompilerOnly) {
        Assert-ProgramOutput '.\Rosetta.exe' @('process.arm64', 'solver') 'solver ok'
    }
    Assert-ProgramOutput '.\lispect.exe' @('verify', 'verified.lisp') 'verified 10 obligations'
    & .\lispect.exe verify overflow.lisp 2>$null
    if ($LASTEXITCODE -eq 0) { throw 'verify accepted an invalid theorem' }
    Assert-ProgramOutput '.\lispect.exe' @('eval', '(+ 20 22)') '42'
    Assert-ProgramOutput '.\lispect.exe' @('run', 'script.lisp', '2') '2|1|Go!'
    Assert-ProgramOutput '.\lispect.exe' @('run', 'windows-process.lisp') 'process ok'
    $work = Join-Path ([IO.Path]::GetTempPath()) ("lispect test " + [guid]::NewGuid())
    New-Item -Type Directory -Path $work | Out-Null
    try {
        $exe = Join-Path $work 'verified app.exe'
        & .\lispect.exe build --verified verified.lisp -o $exe
        if ($LASTEXITCODE -ne 0) { throw 'verified build failed' }
        Assert-ProgramOutput $exe @() '42|9223372036854775807'
        $savedCompiler = $env:LISPECT_ZIG
        try {
            $env:LISPECT_ZIG = Join-Path $work 'missing zig.exe'
            & .\lispect.exe build closures.lisp -o $exe 2>$null
            if ($LASTEXITCODE -eq 0) { throw 'build accepted a missing compiler' }
            Assert-ProgramOutput $exe @() '42|9223372036854775807'
        } finally {
            $env:LISPECT_ZIG = $savedCompiler
        }
        if ($SelfHost) {
            $rebuilt = Join-Path $work 'rebuilt lispect.exe'
            & .\lispect.exe build lispect.lisp -o $rebuilt
            if ($LASTEXITCODE -ne 0) { throw 'compiler rebuild failed' }
            $savedRuntime = $env:LISPECT_RUNTIME_DIR
            try {
                $env:LISPECT_RUNTIME_DIR = $PSScriptRoot
                $second = Join-Path $work 'generation 2.exe'
                & $rebuilt build lispect.lisp -o $second
                if ($LASTEXITCODE -ne 0) { throw 'second compiler rebuild failed' }
                $baseline = $null
                foreach ($compiler in @('.\lispect.exe', $rebuilt, $second)) {
                    $c = Join-Path $work 'compiler.c'
                    & $compiler emit-c lispect.lisp > $c
                    if ($LASTEXITCODE -ne 0 -or (Get-Item $c).Length -eq 0) {
                        throw "emit-c failed for $compiler"
                    }
                    $hash = (Get-FileHash $c -Algorithm SHA256).Hash
                    Write-Host "$compiler emit-c SHA256 $hash"
                    if ($baseline -and $baseline -ne $hash) { throw 'compiler output changed' }
                    $baseline = $hash
                    Assert-ProgramOutput $compiler @('eval', '(+ 20 22)') '42'
                    Assert-ProgramOutput $compiler @('verify', 'verified.lisp') 'verified 10 obligations'
                }
                Assert-ProgramOutput $second @('run', 'closures.lisp') '42'
                Write-Host 'Two Windows rebuilds produced identical C and passed execution checks.'
            } finally {
                $env:LISPECT_RUNTIME_DIR = $savedRuntime
            }
        }
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
    Write-Host 'Lispect Windows checks passed.'
} finally {
    Pop-Location
}
