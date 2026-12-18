#!/usr/bin/env bash

# Checks and runs the Umka files the Umka converter (converter/umka, its own XSL) generated; the runtime class files in
# workumka J2SEForUmkaLibraryUmkaM are hand owned Umka source. A project is one program: the runtime, the Umka sources of
# the dependencies (META-INF/umka/src of their jars) and this project are copied to one tree and UmkaProgramGenerator writes
# jprogram.um (one module: class ids, globals, prototypes, the runtime, every file, method dispatchers, field accessors and a
# main that runs the static initializer of every class). umka compiles (type checks) every function of the module, called or
# not, before the run: an undefined name, a type or argument count error or a syntax error fails the project, and so does a
# class or member the program does not have (reported by the generator).
# Run check (Umka integration s1, 2026-12-17; always runs, the flags no longer turn it off): umka runs jprogram.um with a
# random key as its argument, under a timeout. The run must exit 0 and its last two non-empty stdout lines (CR stripped)
# must be exactly "Umka static initializers key: <key>" and "Umka static initializers run: N (K left an exception)", N the
# number of static initializers the generator wrote ("Umka static initializers: N") and K the number of
# "Umka static initializer <Class> left exception " lines (a Java throwable an initializer left, reported and reset).
# An Umka run time error, a crash, an exit inside an initializer, a timeout or a missing or wrong line fails the project:
# "Umka build failures: <reason>". Success prints "Umka run checked: <artifactId> key line ok, K left an exception".
# This project's sources are written to <output>/src.
# Arguments: source_dir output_dir object_dir dependency_dir runtime_dir compiler "flags" artifactId fail_on_error
# UMKA_EXE in the environment overrides the compiler (umka.exe can move); UMKA_RUN_TIMEOUT the compile + run timeout (default 3000 s).

set -uo pipefail

export PATH="/usr/local/bin:/usr/bin:/bin:$PATH"
export LC_ALL=C

source_dir="$(cygpath -u "$1")"
output_dir="$(cygpath -u "$2")"
object_dir="$(cygpath -u "$3")"
dependency_dir="$(cygpath -u "$4")"
runtime_dir="$(cygpath -u "$5")"
compiler="$(cygpath -u "${UMKA_EXE:-$6}")"
artifact="$8"
fail_on_error="${9:-true}"
generator="G:/mnt/bc/mydev/work/allbinary_src/JavaAsXmlToLanguageLibraryM/src/main/java/org/allbinary/converter/umka/UmkaProgramGenerator.java"

if [ ! -d "$source_dir" ]; then
    echo "No Umka sources: $source_dir"
    exit 0
fi

failed() {
    echo "Umka build failures: $1"
    echo "Umka build failed: $artifact" >&2
    if [ "$fail_on_error" = "true" ]; then
        exit 1
    fi
    exit 0
}

rm -rf "$output_dir" "$object_dir"
tree="$object_dir/tree"
mkdir -p "$output_dir/src" "$output_dir/modules/$artifact" "$tree"
cp -R "$source_dir/." "$output_dir/src/"
# The sources again under modules/<artifactId>: all dependency jars are unpacked into one folder, so a class two modules
# have (a platform variant and its No*/Null*/None* stub) is only told apart there
cp -R "$source_dir/." "$output_dir/modules/$artifact/"
cp -R "$runtime_dir/." "$tree/"
if [ -d "$dependency_dir/src" ]; then
    cp -R "$dependency_dir/src/." "$tree/"
fi
# A file more dependency modules have: the one of a module that is not a No*/Null*/None* stub, else the one with more
# functions (a superset satisfies code written against the smaller one)
if [ -d "$dependency_dir/modules" ]; then
    perl -e '
        use strict;
        my ($modules, $target) = @ARGV;
        my %candidates;
        opendir(my $dir, $modules) or exit 0;
        my @names = sort grep { !/^\./ && -d "$modules/$_" } readdir($dir);
        closedir($dir);
        for my $module (@names) {
            my @stack = ("");
            while (@stack) {
                my $relative = shift @stack;
                my $path = $relative eq "" ? "$modules/$module" : "$modules/$module/$relative";
                if (-d $path) {
                    opendir(my $sub, $path) or next;
                    push @stack, map { $relative eq "" ? $_ : "$relative/$_" } grep { !/^\./ } readdir($sub);
                    closedir($sub);
                } elsif ($relative =~ /\.um$/) {
                    push @{$candidates{$relative}}, $module;
                }
            }
        }
        sub stub { return $_[0] =~ /^(No|Null|None)[A-Z]/ ? 1 : 0; }
        sub members {
            my ($file) = @_;
            open(my $in, "<", $file) or return 0;
            my $count = 0;
            while (my $line = <$in>) { $count++ if $line =~ /^fn /; }
            close($in);
            return $count;
        }
        for my $relative (sort keys %candidates) {
            my @list = @{$candidates{$relative}};
            next if @list < 2;
            my $best = $list[0];
            for my $module (@list[1..$#list]) {
                my ($a, $b) = (stub($best), stub($module));
                if ($a != $b) {
                    $best = $module if $a;
                } elsif (members("$modules/$module/$relative") > members("$modules/$best/$relative")) {
                    $best = $module;
                }
            }
            print "Umka duplicate file $relative: using $best (of @list)\n";
            system("cp", "$modules/$best/$relative", "$target/$relative");
        }
    ' "$dependency_dir/modules" "$tree"
fi
cp -R "$source_dir/." "$tree/"
echo "Umka files: $(find "$source_dir" -type f -name '*.um' | wc -l)"

# A deep project folder plus a deep package can pass the Windows 260 character path limit, so the program is made in a
# short temporary copy of the tree
short_tree="$(mktemp -d /tmp/umkaXXXXXX)"
trap 'rm -rf "$short_tree"' EXIT
cp -R "$tree/." "$short_tree/"
cd "$short_tree" || exit 1
generated="$(java "$generator" . jprogram.um -clinits)" || { echo "$generated"; failed "UmkaProgramGenerator failed"; }
generated="${generated//$'\r'/}"
echo "$generated" | grep -v 'same name interface'
# The classes the program has, so an optional dependency adder adds only classes no file defines
grep -h -o -E "^// j(class|interface) [A-Za-z0-9_]+" -r --include='*.um' . | while read -r a b c; do echo "$c"; done | sort -u > "$object_dir/defined.txt"
cp jprogram.um "$object_dir/"
expected="$(echo "$generated" | grep -E '^Umka static initializers: [0-9]+$' | tail -1)"
expected="${expected##* }"
[ -n "$expected" ] || failed "no 'Umka static initializers: N' line from the generator"

# A class no file of the program defines or a member the program does not have was stubbed: the project fails, so the
# dependency is added or the converter is fixed
stubbed="$(echo "$generated" | grep -c -E '^Umka (missing class|unresolved):')"
[ "$stubbed" = "0" ] || failed "$stubbed missing classes or unresolved members"

# The run: umka compiles the whole module first (parse and type check of every function, called or not, as umka -check
# does; any Error line or a non-zero exit fails the project), then runs every static initializer with the key.
# Umka integration s2 (2026-12-17): one compile instead of umka -check plus the run's own compile (the SWT module compiles
# for 18-36 min), so the run timeout covers the compile too (default 3000 s).
key="$(od -An -tx1 -N12 /dev/urandom | tr -d ' \n')"
[ "${#key}" = "24" ] || failed "no random key"
timeout -k 10 "${UMKA_RUN_TIMEOUT:-3000}" "$compiler" jprogram.um "$key" > run.out 2> run.err
run_status=$?
tr -d '\r' < run.out > run.txt
if grep -q -E '^Error ' run.txt run.err; then
    grep -h -E '^Error ' run.txt run.err | head -20
    failed "umka compile error (exit $run_status)"
fi
lines="$(grep -c -E '^Umka static initializer [A-Za-z0-9_]+ left exception ' run.txt)"
# Every reset line (K of the count line = the reset lines in the build log), then the program's last lines (the key and
# count lines are the last two)
grep -E '^Umka static initializer [A-Za-z0-9_]+ left exception ' run.txt
grep -v -E '^Umka static initializer [A-Za-z0-9_]+ left exception ' run.txt | tail -6
head -c 2000 run.err
[ "$run_status" = "0" ] || failed "run exit $run_status (124 = timeout)"
last="$(grep -v -E '^[[:space:]]*$' run.txt | tail -2)"
keyline="$(echo "$last" | head -1)"
countline="$(echo "$last" | tail -1)"
[ "$keyline" = "Umka static initializers key: $key" ] || failed "the line before the count line is not this build's key line"
[ "$countline" = "Umka static initializers run: $expected ($lines left an exception)" ] || failed "count line '$countline' is not 'Umka static initializers run: $expected ($lines left an exception)'"
echo "Umka run checked: $artifact key line ok, $lines left an exception"
echo "Umka compiled: $artifact"
exit 0
