\set ON_ERROR_STOP on
begin;
insert into core.tenants (slug, name) values ('moi','MOI');
insert into auth.users values ('00000000-0000-0000-0000-0000000000c1');
insert into core.memberships (tenant_id,user_id,role) select id,'00000000-0000-0000-0000-0000000000c1','creator' from core.tenants;
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-0000000000c1',true);
-- same order as saveItem(submit=true) for a new item
insert into content.content_items (tenant_id,title,owner_id,status,requires_medical_review) select id,'Bài',auth.uid(),'producing',true from core.tenants;
insert into content.content_versions (tenant_id,content_item_id,platform,caption,status,planned_at) select tenant_id,id,'instagram','hi','review','2026-12-30T18:00:00Z' from content.content_items;
update content.content_items set status='review';
-- edit caption while in review: allowed, bumps revision
update content.content_versions set caption='hi 2';
select i.code, i.status, v.tracking_code, v.status, v.revision from content.content_items i join content.content_versions v on v.content_item_id=i.id;
-- creator must not approve
savepoint s;
update content.content_versions set status='approved';
rollback;
