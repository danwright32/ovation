#!/bin/bash
CLOSING_SENTENCE_RULE='
my $t = do { local $/; <STDIN> }; $t = "" unless defined $t;
$t =~ s/\r\n?/\n/g;
my $K = qr/(?:close|closes|closed|fix|fixes|fixed|resolve|resolves|resolved)/i;
my $R = qr/(?:[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+)?#[0-9]+/;
my $C = qr/(?<![A-Za-z0-9_])($K):?\s+($R)(?![A-Za-z0-9_])/;
sub plain {
    my $s = shift;
    return 0 unless $s =~ $C;
    $s =~ s/^\s*(?:[-*+]|\d+[.)])\s+//;
    $s =~ s/$C//g;
    $s =~ s/\band\b//gi;
    return $s !~ /[A-Za-z0-9]/;
}
for my $para (split /\n[ \t]*\n/, $t) {
    my @units; my $cur; my $split_next = 1;
    for my $line (split /\n/, $para) {
        my $block = $line =~ /^\s*(?:[-*+]\s|\d+[.)]\s|#{1,6}\s|>)/;
        if (!defined $cur || $split_next || $block) {
            push @units, $cur if defined $cur;
            $cur = $line;
        } else {
            $cur .= " $line";
        }
        $split_next = ($line =~ /[.!?;][)"*_`\x27]*\s*$/ || plain($line)) ? 1 : 0;
    }
    push @units, $cur if defined $cur;
    for my $u (@units) {
        for my $sentence (split /(?<=[.!?;])\s+/, $u) {
            next unless $sentence =~ $C;
            my $verdict = plain($sentence) ? "ok" : "refused";
            while ($sentence =~ /$C/g) { print "$verdict\t$1 $2\n"; }
        }
    }
}
'

closing_sentence_verdicts() {
    perl -e "$CLOSING_SENTENCE_RULE"
}

closing_sentence_refusals() {
    local where="$1" verdicts="$2" verdict ref number
    while IFS=$'\t' read -r verdict ref; do
        [ "$verdict" = "refused" ] || continue
        number="${ref##* }"
        echo "  REFUSED  ${ref} in ${where}: GitHub closes that issue on merge whatever the rest of the sentence says, a \"not\" included (L1018). To close it, give it a sentence of its own: Closes ${number}. To leave it open, write: Part of ${number}"
    done <<< "$verdicts"
}

closing_sentences_in_commits_refused() {
    echo "REFUSED: $1 closing reference(s) in commit messages sit in a sentence saying"
    echo "    something else. The squash merge copies every commit message onto main, where"
}
