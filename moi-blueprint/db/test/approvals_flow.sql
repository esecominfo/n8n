-- Local only. Creator submits, reviewers decide; checks roles, reasons and status changes.
\set ON_ERROR_STOP on
begin;
insert into core.tenants (slug, name) values ('moi','MOI');
insert into auth.users values ('00000000-0000-0000-0000-0000000000c1'),('00000000-0000-0000-0000-0000000000a1'),('00000000-0000-0000-0000-0000000000d1');
insert into core.memberships (tenant_id,user_id,role) select id,'00000000-0000-0000-0000-0000000000c1','creator' from core.tenants;
insert into core.memberships (tenant_id,user_id,role) select id,'00000000-0000-0000-0000-0000000000a1','manager' from core.tenants;
insert into core.memberships (tenant_id,user_id,role) select id,'00000000-0000-0000-0000-0000000000d1','medical_reviewer' from core.tenants;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c1',true);
insert into content.content_items (tenant_id,title,owner_id,status,requires_medical_review) select id,'Bài',auth.uid(),'producing',true from core.tenants;
insert into content.content_versions (tenant_id,content_item_id,platform,caption,status) select tenant_id,id,'instagram','hi','review' from content.content_items;
update content.content_items set status='review';

-- creator cannot decide
savepoint a;
\set ON_ERROR_STOP off
select content.decide_version((select id from content.content_versions limit 1),'marketing','approved');
\set ON_ERROR_STOP on
rollback to savepoint a;

-- manager approves marketing -> still review (needs medical)
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a1',true);
select 'after marketing' as step, content.decide_version((select id from content.content_versions limit 1),'marketing','approved');

-- manager cannot give medical
savepoint b;
\set ON_ERROR_STOP off
select content.decide_version((select id from content.content_versions limit 1),'medical','approved');
\set ON_ERROR_STOP on
rollback to savepoint b;

-- medical reviewer rejects without reason -> error; with reason -> rejected
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000d1',true);
savepoint c;
\set ON_ERROR_STOP off
select content.decide_version((select id from content.content_versions limit 1),'medical','rejected','  ');
\set ON_ERROR_STOP on
rollback to savepoint c;
select 'after medical reject' as step, content.decide_version((select id from content.content_versions limit 1),'medical','rejected','Không được hứa kết quả');
select status from content.content_items;

-- creator fixes caption and resubmits -> revision 2, back to review
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c1',true);
update content.content_versions set caption='hi fixed', status='review';
update content.content_items set status='review';
select revision, status from content.content_versions;

-- both approve revision 2 -> approved
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000a1',true);
select content.decide_version((select id from content.content_versions limit 1),'marketing','approved');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000d1',true);
select 'after both' as step, content.decide_version((select id from content.content_versions limit 1),'medical','approved');
select i.status as item, r.status as version, r.revision, r.marketing_decision, r.medical_decision, r.medical_reason
  from content.review_items r join content.content_items i on i.id = r.item_id;
rollback;
