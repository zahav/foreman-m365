#!/usr/bin/env python3
import json,sys
from jsonschema import Draft202012Validator
try:
    schema=json.load(open(sys.argv[1],encoding='utf-8'))
    instance=json.load(open(sys.argv[2],encoding='utf-8'))
    Draft202012Validator.check_schema(schema)
    errors=sorted(Draft202012Validator(schema).iter_errors(instance),key=lambda e:list(map(str,e.path)))
    print(json.dumps({'valid':not errors,'errors':[{'path':'/'.join(map(str,e.path)),'message':e.message} for e in errors]}))
    sys.exit(0 if not errors else 1)
except Exception as e:
    print(json.dumps({'valid':False,'errors':[{'path':'','message':str(e)}]}))
    sys.exit(2)
