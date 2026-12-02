# Short progress for xcodebuild output: each target when it starts, errors and warnings,
# and the number of compiled files. Call it with: awk -v q="'" -f scripts/xcodebuild-progress.awk
/Resolve Package Graph/ && !resolving { print "      resolving packages…"; resolving = 1; fflush() }
/^Fetching from / { print "      " $0; fflush() }
/(error|warning): / { print "      " $0; fflush() }
/^(SwiftCompile|CompileC|CompileMetalFile) / { files++ }
index($0, "(in target " q) {
    rest = substr($0, index($0, "(in target " q) + 12)
    target = substr(rest, 1, index(rest, q) - 1)
    if (!(target in seen)) {
        seen[target] = 1
        printf "      building %s\n", target
        fflush()
    }
}
END {
    if (files > 0) printf "      compiled %d files\n", files
    else print "      nothing changed since the last build"
}
