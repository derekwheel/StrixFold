import datetime,json,tempfile,unittest,subprocess,sys
from pathlib import Path
from research_window import Window,validate_extended_window

class AuthorizationTests(unittest.TestCase):
 def test_suite_default_only_prints_a_plan(self):
  p=Path(__file__).with_name('long_production_suite.py')
  r=subprocess.run([sys.executable,str(p),'--sizes','120000'],capture_output=True,text=True,check=True)
  self.assertEqual(json.loads(r.stdout)['sizes'],[120000])
 def test_default_cap_needs_no_new_authorization(self):
  self.assertIsNone(validate_extended_window(None,20,None))
  with self.assertRaises(ValueError):Window('no-extension',minutes=40,watch=False)
 def test_approval_is_limited_to_exact_context_duration_and_expiry(self):
  with tempfile.TemporaryDirectory()as d:
   p=Path(d)/'approval.json';r=dict(schema='strixfold-extended-prefill-approval/1',approved=True,tokens=1000000,max_minutes=40,expires_utc=(datetime.datetime.now(datetime.timezone.utc)+datetime.timedelta(hours=4)).isoformat());p.write_text(json.dumps(r))
   self.assertIn('sha256',validate_extended_window(p,40,1000000))
   for minutes,tokens in((41,1000000),(40,500000)):
    with self.assertRaises(ValueError):validate_extended_window(p,minutes,tokens)
   with self.assertRaises(ValueError):Window('no-reserve',minutes=40,recovery_minutes=1,extended_approval=p,workload_tokens=1000000,watch=False)
   r['expires_utc']='2020-01-01T00:00:00+00:00';p.write_text(json.dumps(r))
   with self.assertRaises(ValueError):validate_extended_window(p,40,1000000)

if __name__=='__main__':unittest.main()
