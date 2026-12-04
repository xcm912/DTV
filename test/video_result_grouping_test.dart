import 'package:echotv/models/site.dart';
import 'package:echotv/services/video_result_grouping.dart';
import 'package:flutter_test/flutter_test.dart';

VideoDetail item(String id,String source,{String? year,int count=1,String name='同名站'}) => VideoDetail(
  id:id,source:source,sourceName:name,title:' 测试影片 ',poster:'',year:year,
  playGroups:[PlayGroup(name:'线路',urls:List.generate(count,(i)=>'$id-$i'),titles:[])]);

void main() {
  test('different episode counts and missing years merge without losing versions', () {
    final a=item('a','one',year:'2026'), b=item('b','one',year:'2026',count:12);
    final c=item('c','two');
    final groups=VideoResultGrouping.byTitle([a,b,c,a]);
    expect(groups.length,1);
    expect(groups.values.single,[a,b,c]);
    expect(VideoResultGrouping.bySource(groups.values.single).length,2);
  });
  test('remakes and distinct station identities remain separate', () {
    expect(VideoResultGrouping.byTitle([item('a','one',year:'2020'),item('b','one',year:'2026')]).length,2);
    expect(VideoResultGrouping.bySource([item('a','one'),item('b','two')]).length,2);
  });
}
