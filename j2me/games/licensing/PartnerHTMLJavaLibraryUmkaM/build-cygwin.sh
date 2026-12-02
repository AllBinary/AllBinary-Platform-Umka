#!/usr/bin/env bash

# Checks and runs the Umka files the Umka converter generated. The Umka files are the Goose converter's output translated
# to Umka, so a project is one program like Goose, V and Jule: the hand written runtime, the Umka sources of the
# dependencies (META-INF/umka/src of their jars) and this project are copied to one tree and UmkaProgramGenerator writes
# jprogram.um (one module: class ids, globals, prototypes, the runtime, every file, method dispatchers, field accessors,
# and a main that runs the static initializer of every class; classes of dependencies Maven does not add are reported).
# umka -check (compile only: Umka type checks every function of the module, called or not) checks it: an undefined name,
# a type or argument count error or a syntax error fails the project. When the flags have run, umka then runs the
# program (an uncaught exception in a static initializer or an Umka run time error fails the project).
# This project's sources are written to <output>/src.
# Arguments: source_dir output_dir object_dir dependency_dir runtime_dir compiler "flags" artifactId fail_on_error
# UMKA_EXE in the environment overrides the compiler (umka.exe can move); UMKA_RUN=0 skips the run.

set -uo pipefail

export PATH="/usr/local/bin:/usr/bin:/bin:$PATH"
export LC_ALL=C

source_dir="$(cygpath -u "$1")"
output_dir="$(cygpath -u "$2")"
object_dir="$(cygpath -u "$3")"
dependency_dir="$(cygpath -u "$4")"
runtime_dir="$(cygpath -u "$5")"
compiler="$(cygpath -u "${UMKA_EXE:-$6}")"
read -r -a native_flags <<< "$7"
artifact="$8"
fail_on_error="${9:-true}"
generator="G:/mnt/bc/mydev/work/allbinary_src/JavaAsXmlToLanguageLibraryM/src/main/java/org/allbinary/converter/umka/UmkaProgramGenerator.java"

if [ ! -d "$source_dir" ]; then
    echo "No Umka sources: $source_dir"
    exit 0
fi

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
# functions (a superset satisfies code written against the smaller one), as for Goose and V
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
generated="$(java "$generator" . jprogram.um -clinits)" || { echo "$generated"; exit 1; }
echo "$generated" | grep -v 'same name interface'
# The classes the program has, so an optional dependency adder adds only classes no file defines
grep -h -o -E "^// j(class|interface) [A-Za-z0-9_]+" -r --include='*.um' . | sed 's/^.* //' | sort -u > "$object_dir/defined.txt"
cp jprogram.um "$object_dir/"

# umka -check: parse and type check of the whole module (every function). Any error fails the project.
output="$("$compiler" -check jprogram.um 2>&1)"
status=$?
echo "$output" | head -50
errors=0
if [ "$status" != "0" ] || echo "$output" | grep -q -E '^Error '; then
    errors=1
fi
# A class no file of the program defines (an optional dependency of a dependency or a Java library class the runtime
# does not have) or a member the program does not have was stubbed: the project fails, so the dependency is added or the
# converter is fixed
stubbed="$(echo "$generated" | grep -c -E '^Umka (missing class|unresolved):')"
errors=$((errors + stubbed))
run_status=0
if [ "$errors" = "0" ] && [[ " ${native_flags[*]:-} " == *" run "* ]] && [ "${UMKA_RUN:-1}" != "0" ]; then
    # The program sets up the runtime and runs the static initializer of every class
    run="$(timeout 300 "$compiler" jprogram.um 2>&1)"
    run_status=$?
    echo "$run" | tail -8
    [ "$run_status" != "0" ] && echo "Umka run failed: exit $run_status"
fi
if [ "$errors" = "0" ] && [ "$run_status" = "0" ]; then
    echo "Umka compiled: $artifact"
    exit 0
fi
echo "Umka errors: $errors (umka -check exit $status, run exit $run_status)"
echo "Umka build failed: $artifact" >&2
if [ "$fail_on_error" = "true" ]; then
    exit 1
fi
exit 0
