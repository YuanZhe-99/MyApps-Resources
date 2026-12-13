import 'src/resource.dart';
import 'src/anime_garden.dart';
export 'src/resource.dart';
export 'src/anime_garden.dart';

const resourceSources = <String, Source>{
  'animeGarden': (name: 'Anime Garden', create: GardenClient.new),
};
