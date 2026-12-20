import sys,unittest
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'src/agent'))
import travel_tools as t
class Tools(unittest.TestCase):
 def test_flights(self): self.assertEqual(t.flight_search('Seattle')['airlines'],['Delta','Alaska'])
 def test_unknown(self): self.assertEqual(t.flight_search('Paris')['airlines'],[])
 def test_budget(self): self.assertEqual(t.calculate_budget(800,350,250)['remaining_usd'],'200')
 def test_invalid(self):
  with self.assertRaises(ValueError): t.calculate_budget(800,-1,0)
 def test_weather(self):
  with patch.object(t,'_get',side_effect=[{'properties':{'forecast':'https://api.weather.gov/gridpoints/test'}},{'properties':{'periods':[{'name':'Today','temperature':50,'temperatureUnit':'F','shortForecast':'Rain'}]}}]):
   self.assertEqual(t.get_weather('Seattle')['periods'][0]['shortForecast'],'Rain')
 def test_weather_unknown(self): self.assertIn('error',t.get_weather('Paris'))
