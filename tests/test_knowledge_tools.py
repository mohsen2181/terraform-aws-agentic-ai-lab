import os
import sys
import unittest
from pathlib import Path
from unittest.mock import patch
from botocore.exceptions import ClientError
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'src/agent'))
from knowledge_tools import retrieve_knowledge

class RetrievalTests(unittest.TestCase):
    @patch.dict(os.environ, {'KNOWLEDGE_BASE_ID':'test'})
    @patch('knowledge_tools.boto3.client')
    def test_evidence(self, client):
        client.return_value.retrieve.return_value = {'retrievalResults':[{'content':{'text':'USD 25'},'location':{'s3Location':{'uri':'s3://bucket/policies/cancellation-policy.md'}},'score':0.63}]}
        self.assertEqual(retrieve_knowledge('fee')['passages'][0]['source'], 'cancellation-policy.md')
        self.assertEqual(client.return_value.retrieve.call_args.kwargs['knowledgeBaseId'], 'test')
    @patch.dict(os.environ, {'KNOWLEDGE_BASE_ID':'test'})
    @patch('knowledge_tools.boto3.client')
    def test_failure(self, client):
        client.return_value.retrieve.side_effect = ClientError({'Error':{'Code':'AccessDeniedException','Message':'denied'}}, 'Retrieve')
        self.assertEqual(retrieve_knowledge('fee')['passages'], [])
    def test_empty(self):
        self.assertIn('error', retrieve_knowledge(' '))
