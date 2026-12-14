#! /usr/bin/perl
use strict;
use IPC::Open2;
use POSIX ':sys_wait_h';
use File::Temp qw/tempdir/;
use JSON::Parse 'json_file_to_perl';
use Test::More tests => 6;

sub run_command {
	my $command = shift;
	my $content = shift;
	my $dir = shift;
	my $prefix = shift;
	my $pid = open2(my $child_in, my $child_out, "$^X ./$command $dir/$prefix $prefix") or die "$!";
	print $child_out $content;
	close $child_in;
	close $child_out;
	waitpid $pid, 0;
	return $dir;
}

my $dir = tempdir('/tmp/plrtest_XXXX');

{
	run_command('cts.pl', <<~'EOD', $dir, 'plrTest0');
  "]O Family
  ja:家族;Family",\オントロジー,,,
  "NuclearFamily
  ja:核家族;nuclear family",child ja:子;child,Person,,
  EOD
	my $p = json_file_to_perl("$dir/plrTest0_stylesheet.jsonld");
	is_deeply($p,
						{'@context' => 'http://PUBLIC/ontologies/menuContext.jsonld'},
						'empty stylesheet');
}

{
	run_command('cts.pl', <<~'EOD', $dir, 'plrTest1');
  ]T NoVital S ja:バイタルなし;No Vital,,,,
  VitalSign N,,,,
  EOD
	my $p = json_file_to_perl("$dir/plrTest1_stylesheet.jsonld");
	is($p->{'timeline'}->{'timeline'}->[0]->{'@id'},
		 'NoVital',
		 'non-empty stylesheet');
}

# 限定の行：「語 印」は前のとおり defines に、「始点のクラス 属性… 印」は ontoRU の単位限定にし、
# 対象を限定の対象（ONTOrt：クラス ontoR03 と、@list の属性の列 ontoR04）で書く（plrDart の経路の限定の決め 2026-12-15）
{
	run_command('cts.pl', <<~'EOD', $dir, 'plrTest2');
  "]O Test ja:試験;Test",,
  "]R TEST.restriction ja:試験;Test",,
  retrieved n,,
  Task begin h,,
  Task -sub begin hI,,
  owner name y,,
  EOD
	my $p = json_file_to_perl("$dir/plrTest2_stylesheet_restriction0.jsonld");
	my $r = $p->{'restriction'};
	is_deeply($r->{'defines'}, [{'#retrieved' => 'n'}], 'a row of one word and a mark stays in defines');
	my $task = {'@type' => 'ONTOrt', 'ontoR03' => {'@id' => '#Task'},
		'ontoR04' => {'@list' => [{'@id' => '#begin'}]}};
	my $inverse = {'@type' => 'ONTOrt', 'ontoR03' => {'@id' => '#Task'},
		'ontoR04' => {'@list' => [{'inversePath' => {'@id' => '#sub'}}, {'@id' => '#begin'}]}};
	my $noClass = {'@type' => 'ONTOrt', 'ontoR04' => {'@list' => [{'@id' => '#owner'}, {'@id' => '#name'}]}};
	is_deeply($r->{'ontoRU'}, [
		{'ontoR00' => $task, 'ontoR01' => '_ontoR1'},
		{'ontoR00' => $inverse, 'ontoR01' => '_ontoR1'},
		{'ontoR00' => $inverse, 'ontoR01' => '_ontoR4'},
		{'ontoR00' => $noClass, 'ontoR01' => '_ontoR7'},
	], 'a row of a path and a mark is a unit restriction per mark letter, on a restriction target');
}

# 経路の行の印に限定方法の無い文字（排他 x）があれば止める（出力を作らない）
{
	run_command('cts.pl', <<~'EOD', $dir, 'plrTest3');
  "]O Test ja:試験;Test",,
  "]R TEST.restriction ja:試験;Test",,
  Task begin x,,
  EOD
	ok(!-e "$dir/plrTest3_stylesheet_restriction0.jsonld", 'a path row with a mark of no restriction mode stops');
}

# 経路の属性の所にクラスの名前があれば止める
{
	run_command('cts.pl', <<~'EOD', $dir, 'plrTest4');
  "]O Test ja:試験;Test",,
  "]R TEST.restriction ja:試験;Test",,
  Task Event h,,
  EOD
	ok(!-e "$dir/plrTest4_stylesheet_restriction0.jsonld", 'a class in the property path stops');
}

done_testing();

