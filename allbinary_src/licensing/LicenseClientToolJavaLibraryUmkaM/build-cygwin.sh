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
# A file more dependency modules have (Umka integration s13, 2026-12-23, coordinator decisions after the J2MEUtil finding):
# the copy Java loads. 1) The JAVA module's class path order: java-classpath-order.txt next to this script (artifactIds,
# from mvn dependency:build-classpath on the Java module, written by umkaint/javacp13.sh), a copy of module <a>Umka ranked
# by <a>'s position. 2) Copies of modules the Java class path does not have (Umka-only dependencies) after those, in the
# Umka module's own Maven class path order (dependency:build-classpath, execution umka-classpath,
# target/umka-classpath.txt, same filters as the unpack; each jar carries its files under META-INF/umka/modules/<artifactId>,
# so an entry's artifactId ranks the copies: a jar by its file name without -<version>.jar, a classes folder by its
# modules/<artifactId> folder). Every pick that differs from the old rule (not a No*/Null*/None* stub, else more functions)
# is logged ("Umka duplicate pick differs from the old rule"). A copy neither order ranks, or a missing order file when the
# project has a duplicate, is logged as "Umka duplicate fallback:" and fails the project (0 required; no silent fallback).
classpath_file="$(dirname "$object_dir")/umka-classpath.txt"
java_order_file="$(dirname "$0")/java-classpath-order.txt"
dropped_file="$object_dir/umka-dropped-members.txt"
: > "$dropped_file"
duplicates=""
if [ -d "$dependency_dir/modules" ]; then
    duplicates="$(perl -e '
        use strict;
        my ($modules, $target, $classpath, $javaorder, $droppedfile) = @ARGV;
        # the members (functions fn Class__member, fields of // jfield lines) a dropped copy has and the used copy lacks:
        # UmkaProgramGenerator makes them NoSuchMethodError/NoSuchFieldError stubs instead of failing (UMKA_DROPPED_MEMBERS)
        my %dropped;
        sub defined_members {
            my ($file) = @_;
            my %members;
            open(my $in, "<", $file) or return %members;
            while (my $line = <$in>) {
                if ($line =~ /^fn ([A-Za-z0-9_]+?)__([A-Za-z0-9_]+)\(/) { $members{"$1 $2"} = 1; }
                elsif ($line =~ /^\/\/\s*jfield\s+([A-Za-z0-9_]+)\s+(.*)$/) {
                    my $class = $1;
                    $members{"$class field_$_"} = 1 for grep { $_ ne "" } split(/\s+/, $2);
                }
            }
            close($in);
            return %members;
        }
        my %rank;
        my %javarank;
        my $javafile = 0;
        if (open(my $jo, "<", $javaorder)) {
            $javafile = 1;
            my $position = 0;
            while (my $line = <$jo>) {
                $line =~ s/[\r\n\s]//g;
                next if $line eq "";
                $javarank{$line . "Umka"} = $position unless exists $javarank{$line . "Umka"};
                # the Umka poms use the polyglot fork X-for-polyglot where Java has the upstream X (microemu-midp,
                # microemu-cldc): the fork copy stands at the place of X
                $javarank{$line . "-for-polyglotUmka"} = $position unless exists $javarank{$line . "-for-polyglotUmka"};
                $position++;
            }
            close($jo);
            print "Umka java class path order: " . scalar(keys %javarank) . " artifacts\n";
        } else {
            print "Umka java class path order: no file $javaorder\n";
        }
        my $umkafile = 0;
        if (open(my $cp, "<", $classpath)) {
            $umkafile = 1;
            local $/;
            my $text = <$cp>;
            close($cp);
            $text =~ s/[\r\n]//g;
            my $position = 0;
            for my $entry (split(/;/, $text)) {
                next if $entry eq "";
                $entry =~ s/\\/\//g;
                my @names;
                if ($entry =~ /\.jar$/i) {
                    my $base = $entry;
                    $base =~ s/^.*\///;
                    # the version: digits and dots, then an optional -QUALIFIER (1.0.0-SNAPSHOT, 2.0.2-SPECIAL-SNAPSHOT); an
                    # artifactId part like -135Umka (microemu-jsr-135Umka-2.0.4.jar) is not a version
                    push @names, $1 if $base =~ /^(.+?)-(\d[\d.]*(?:-[A-Za-z][A-Za-z0-9-]*)?)\.jar$/i;
                } else {
                    my $folder = $entry;
                    if (!-d "$folder/META-INF/umka/modules") {
                        # a G:/... folder seen by an MSYS (/g/...) or Cygwin (/cygdrive/g/...) perl
                        my ($msys, $cygwin) = ($folder, $folder);
                        $msys =~ s/^([A-Za-z]):/\/\l$1/;
                        $cygwin =~ s/^([A-Za-z]):/\/cygdrive\/\l$1/;
                        $folder = -d "$msys/META-INF/umka/modules" ? $msys : $cygwin;
                    }
                    if (opendir(my $md, "$folder/META-INF/umka/modules")) {
                        push @names, grep { !/^\./ } readdir($md);
                        closedir($md);
                    }
                }
                for my $name (@names) { $rank{$name} = $position unless exists $rank{$name}; }
                $position++;
            }
            print "Umka class path order: " . scalar(keys %rank) . " artifacts\n";
        } else {
            print "Umka class path order: no class path file $classpath\n";
        }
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
            my $old = $list[0];
            for my $module (@list[1..$#list]) {
                my ($a, $b) = (stub($old), stub($module));
                if ($a != $b) {
                    $old = $module if $a;
                } elsif (members("$modules/$module/$relative") > members("$modules/$old/$relative")) {
                    $old = $module;
                }
            }
            print "Umka duplicate fallback: $relative: no java class path order file\n" if !$javafile;
            print "Umka duplicate fallback: $relative: no umka class path file\n" if !$umkafile;
            # Java order first, then Umka-only modules in Umka Maven order
            my %key;
            for my $module (@list) {
                if (exists $javarank{$module}) { $key{$module} = $javarank{$module}; }
                elsif (exists $rank{$module}) { $key{$module} = 1000000 + $rank{$module}; }
            }
            my @ranked = sort { $key{$a} <=> $key{$b} } grep { exists $key{$_} } @list;
            my @unranked = grep { !exists $key{$_} } @list;
            print "Umka duplicate fallback: $relative: on neither class path: @unranked\n" if @unranked;
            my $best = @ranked ? $ranked[0] : $old;
            my $by = exists $javarank{$best} ? "java" : (exists $rank{$best} ? "umka" : "old rule");
            print "Umka duplicate file $relative: using $best (of @list) by $by class path\n";
            print "Umka duplicate pick differs from the old rule: $relative: class path $best ($by), old rule $old\n" if $best ne $old;
            system("cp", "$modules/$best/$relative", "$target/$relative");
            my %used = defined_members("$modules/$best/$relative");
            for my $module (grep { $_ ne $best } @list) {
                my %other = defined_members("$modules/$module/$relative");
                for my $member (keys %other) { $dropped{$member} = 1 unless exists $used{$member}; }
            }
        }
        if (open(my $out, ">", $droppedfile)) {
            print $out "$_\n" for sort keys %dropped;
            close($out);
        }
        print "Umka duplicate dropped members: " . scalar(keys %dropped) . "\n";
    ' "$dependency_dir/modules" "$tree" "$classpath_file" "$java_order_file" "$dropped_file")"
    echo "$duplicates"
    fallbacks="$(echo "$duplicates" | grep -c -E '^Umka duplicate fallback:')"
    if [ "$fallbacks" != "0" ]; then
        failed "$fallbacks dependency file copies chosen without the class path order"
    fi
fi
cp -R "$source_dir/." "$tree/"
echo "Umka files: $(find "$source_dir" -type f -name '*.um' | wc -l)"

# A deep project folder plus a deep package can pass the Windows 260 character path limit, so the program is made in a
# short temporary copy of the tree
short_tree="$(mktemp -d /tmp/umkaXXXXXX)"
trap 'rm -rf "$short_tree"' EXIT
cp -R "$tree/." "$short_tree/"
cd "$short_tree" || exit 1
generated="$(UMKA_DROPPED_MEMBERS="$(cygpath -w "$dropped_file")" java "$generator" . jprogram.um -clinits)" || { echo "$generated"; failed "UmkaProgramGenerator failed"; }
# Members only a dropped duplicate copy has, used by the program: NoSuchMethodError/NoSuchFieldError stubs (logged, counted)
echo "Umka NoSuchMethodError stubs: $(echo "$generated" | grep -c -E '^Umka NoSuchMethodError stub:')"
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
