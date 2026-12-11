use strict;
use warnings;
use JSON::PP ();
local $/;
my ($example, $current) = @ARGV;
sub read_bytes {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "Cannot open $path: $!\n";
    return <$fh> // '';
}
my $json = JSON::PP->new->utf8->canonical->pretty;
my $raw = defined($current) ? read_bytes($current) : "{}\n";
my $data = eval { $json->decode($raw) };
ref($data) eq 'HASH' or die "settings.json must contain a valid JSON object. No changes written.\n";
my $example_data = $json->decode(read_bytes($example));
my $entry = $example_data->{hooks}{UserPromptSubmit}[0];
my $command = $entry->{hooks}[0]{command};
if (!exists $data->{hooks}) { $data->{hooks} = {}; }
ref($data->{hooks}) eq 'HASH' or die "Existing hooks is not an object.\n";
my $hooks = $data->{hooks};
if (!exists $hooks->{UserPromptSubmit}) { $hooks->{UserPromptSubmit} = []; }
ref($hooks->{UserPromptSubmit}) eq 'ARRAY' or die "Existing UserPromptSubmit is not an array.\n";
my $already = 0;
for my $group (@{$hooks->{UserPromptSubmit}}) {
    next unless ref($group) eq 'HASH' && ref($group->{hooks}) eq 'ARRAY';
    for my $h (@{$group->{hooks}}) {
        next unless ref($h) eq 'HASH' && !ref($h->{command});
        my $prior = $h->{command} // '';
        if ($prior =~ m{(?:^|/)check-ip\.sh(?:["'\s]|$)}) {
            die "Found an older check-ip.sh hook. Review and remove that entry before installing.\n";
        }
        $already = 1 if $prior eq $command && !length($group->{matcher} // '') &&
            ($h->{type} // '') eq 'command' && !$h->{async};
    }
}
if ($already) { print $raw; }
else { push @{$hooks->{UserPromptSubmit}}, $entry; print $json->encode($data); }
