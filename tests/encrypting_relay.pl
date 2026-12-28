#!/usr/bin/perl
# Stands in front of a PostgreSQL server without encryption and encrypts, so the tests can use verified connections.
#
#   encrypting_relay.pl <address of the server> <certificate> <key> <mode>
#
# It writes the port where it listens, on 127.0.0.1. For each connection it answers the request to encrypt, and then OpenSSL
# (`openssl s_server`) decrypts what arrives for the server. The mode `usual` keeps the groups that OpenSSL has by default, and
# the others only have ML-KEM-1024. The mode `early` adds bytes that are not encrypted after the answer, as somebody in the
# middle could.
use strict;
use warnings;
use IO::Select;
use IO::Socket::INET;
use IPC::Open2;

my ($server_address, $certificate, $key, $mode) = @ARGV;
$SIG{CHLD} = 'IGNORE';
$SIG{PIPE} = 'IGNORE';
$| = 1;

# Passes bytes both ways between two pairs of handles until one side ends.
sub relay {
  my ($first_input, $first_output, $second_input, $second_output) = @_;
  my %other = (fileno($first_input) => $second_output, fileno($second_input) => $first_output);
  my $select = IO::Select->new($first_input, $second_input);
  while (my @ready = $select->can_read) {
    for my $handle (@ready) {
      my $count = sysread($handle, my $bytes, 65_536);
      return unless $count;
      my $output = $other{fileno $handle};
      for (my $done = 0; $done < $count;) {
        $done += syswrite($output, $bytes, $count - $done, $done) // return;
      }
    }
  }
}

my $listener = IO::Socket::INET->new(Listen => 5, LocalAddr => '127.0.0.1', LocalPort => 0) or die "listen: $!";
print $listener->sockport, "\n";
while (my $client = $listener->accept) {
  next if fork;
  sysread($client, my $request, 8);
  die 'not a request to encrypt' unless $request eq pack('N2', 8, 80_877_103);
  syswrite($client, $mode eq 'early' ? "S\x15\x03\x03" : 'S');
  # OpenSSL listens on a port of its own, which it writes, and takes one connection.
  my $process = open2(my $decrypted, my $to_encrypt, 'openssl', 's_server', '-quiet', '-naccept', '1', '-accept',
    '127.0.0.1:' . (my $port = 20_000 + $$ % 20_000), '-cert', $certificate, '-key', $key,
    $mode eq 'usual' ? () : ('-groups', 'MLKEM1024'));
  my $encrypted;
  for (1 .. 100) {
    $encrypted = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $port) and last;
    select(undef, undef, undef, 0.02);
  }
  die "OpenSSL does not listen: $!" unless $encrypted;
  my $server = IO::Socket::INET->new(PeerAddr => $server_address, PeerPort => 5432) or die "connect: $!";
  if (fork) { relay($client, $client, $encrypted, $encrypted) }
  else { relay($decrypted, $to_encrypt, $server, $server) }
  kill 'TERM', $process;
  exit;
}
