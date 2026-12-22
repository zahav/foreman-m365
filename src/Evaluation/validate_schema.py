#!/usr/bin/env python3
import json,sys
from jsonschema import Draft202012Validator
try:
    schema=json.load(open(sys.argv[1],encoding='utf-8'))
    if sys.argv[2] == '-':
        instance=json.load(sys.stdin)
    else:
        instance=json.load(open(sys.argv[2],encoding='utf-8'))
    Draft202012Validator.check_schema(schema)
    if len(sys.argv) > 3 and sys.argv[3] == '--summary':
        valid=Draft202012Validator(schema).is_valid(instance)
        print(json.dumps({'valid':valid,'errors':[]}))
    else:
        errors=sorted(Draft202012Validator(schema).iter_errors(instance),key=lambda e:list(map(str,e.path)))
        valid=not errors
        print(json.dumps({'valid':valid,'errors':[{'path':'/'.join(map(str,e.path)),'message':e.message} for e in errors]}))
    sys.exit(0 if valid else 1)
except Exception as e:
    print(json.dumps({'valid':False,'errors':[{'path':'','message':str(e)}]}))
    sys.exit(2)
