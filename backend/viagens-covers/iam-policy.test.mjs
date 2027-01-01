import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const doc=JSON.parse(await readFile(new URL('./iam-policy.template.json',import.meta.url),'utf8'));
const root='arn:aws:s3:::APPROVED_PRIVATE_MIAU_BUCKET';
const prefix=root+'/miau-viagens/covers-v1/*';
test('IAM scope is only the approved bucket and exclusive prefix, HTTPS',()=>{
 const allowed=new Set(['s3:GetBucketLocation','s3:GetBucketVersioning','s3:ListBucketVersions','s3:GetObject','s3:GetObjectVersion','s3:PutObject','s3:DeleteObjectVersion']);
 for(const statement of doc.Statement){
   assert.equal(statement.Effect,'Allow');
   assert.equal(statement.Condition.Bool['aws:SecureTransport'],'true');
   for(const action of Array.isArray(statement.Action)?statement.Action:[statement.Action]){
     assert(allowed.has(action),action);
     if(['s3:GetBucketLocation','s3:GetBucketVersioning','s3:ListBucketVersions'].includes(action))assert.equal(statement.Resource,root);
     else assert.equal(statement.Resource,prefix);
     if(action==='s3:ListBucketVersions')assert.equal(statement.Condition.StringLike['s3:prefix'],'miau-viagens/covers-v1/*');
     if(action==='s3:PutObject'){
       assert.equal(statement.Condition.StringEquals['s3:x-amz-server-side-encryption'],'AES256');
       assert(statement.Condition.StringEquals['s3:if-none-match']==='*'||statement.Condition.Null?.['s3:if-match']==='false');
     }
   }
 }
 assert(!doc.Statement.some(s=>JSON.stringify(s.Action).includes('s3:DeleteObject"')));
});
