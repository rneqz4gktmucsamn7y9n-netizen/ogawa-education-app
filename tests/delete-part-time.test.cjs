const assert=require('node:assert/strict');
const fs=require('node:fs');
const vm=require('node:vm');
const path=require('node:path');
const app=fs.readFileSync(path.join(__dirname,'../app.js'),'utf8');
function setup({admin=true,type='アルバイト',fail=false}={}){
 const elements={};function el(k){return elements[k]??={value:'',checked:false,hidden:false,disabled:false,style:{},dataset:{},children:[],innerHTML:'',textContent:'',classList:{add(){},remove(){},toggle(){}},querySelectorAll(){return []},querySelector(){return el('submit')},setAttribute(){},append(v){this.children.push(v)},reset(){},showModal(){this.open=true},close(){this.open=false},addEventListener(){}};}
 const person={id:'11111111-1111-1111-1111-111111111111',name:'削除対象',type,date:'2026-10-01',store:'あびこ店',mentor:'店長',v:Array(12).fill(3),updated:'2026-12-07T00:00:00Z'};
 let calls=[];const cloud={isAdmin:admin,role:'editor',records:[person,{...person,id:'22222222-2222-2222-2222-222222222222',name:'残す人'}],loginUsersForDeletion:async()=>[{user_id:'account1',display_name:'本人',email:'person@example.com',is_admin:false},{user_id:'owner',display_name:'管理者',email:'owner@example.com',is_admin:true}],deletePartTime:async(...args)=>{calls.push(args);if(fail)throw Error('サーバーが削除を拒否');return {deleted_staff:args[0].id,deleted_login:args[2]};}};
 cloud.deleteEmployee=cloud.deletePartTime;
 const ctx={window:{ogawaCloud:cloud},document:{querySelector:el,querySelectorAll:()=>[],createElement:()=>el('created-'+Math.random()),addEventListener(){}},location:{pathname:'/index.html',hash:''},Intl,Date,setInterval(){},setTimeout(){}};
 vm.createContext(ctx);vm.runInContext(app,ctx);return {ctx,el,cloud,person,calls};
}
(async()=>{
 let s=setup({admin:false});vm.runInContext('openDetail(staff[0].id)',s.ctx);assert.equal(s.el('#detail-body').children.length,0);await vm.runInContext('openStaffDeletion(staff[0])',s.ctx);assert(!s.el('#delete-staff-dialog').open);
 s=setup({type:'新入社員'});vm.runInContext('openDetail(staff[0].id)',s.ctx);assert.equal(s.el('#detail-body').children.length,1);await vm.runInContext('openStaffDeletion(staff[0])',s.ctx);assert.equal(s.el('#delete-staff-title').textContent,'退職した社員を完全削除');s.el('#delete-staff-confirm-name').value=s.person.name;s.el('#delete-login').value='none';s.el('#delete-staff-understood').checked=true;await s.el('#delete-staff-form').onsubmit({preventDefault(){}});assert.equal(s.calls.length,1);assert.equal(vm.runInContext('staff.length',s.ctx),1);
 s=setup({admin:false,type:'新入社員'});await vm.runInContext('openStaffDeletion(staff[0])',s.ctx);assert(!s.el('#delete-staff-dialog').open);
 s=setup({type:'その他'});vm.runInContext('openDetail(staff[0].id)',s.ctx);assert.equal(s.el('#detail-body').children.length,0);
 s=setup();vm.runInContext('openDetail(staff[0].id)',s.ctx);assert.equal(s.el('#detail-body').children.length,1);await vm.runInContext('openStaffDeletion(staff[0])',s.ctx);assert(s.el('#delete-staff-dialog').open);assert(!s.el('#delete-login').innerHTML.includes('value="owner"'));
 s.el('#delete-staff-confirm-name').value='別人';s.el('#delete-login').value='none';s.el('#delete-staff-understood').checked=true;await s.el('#delete-staff-form').onsubmit({preventDefault(){}});assert.equal(s.calls.length,0);
 s.el('#delete-staff-confirm-name').value=s.person.name;await s.el('#delete-staff-form').onsubmit({preventDefault(){}});assert.equal(s.calls[0][2],null);assert.equal(vm.runInContext('staff.length',s.ctx),1);assert.equal(vm.runInContext('staff[0].name',s.ctx),'残す人');assert(!s.el('#delete-staff-dialog').open);
 s=setup({fail:true});await vm.runInContext('openStaffDeletion(staff[0])',s.ctx);s.el('#delete-staff-confirm-name').value=s.person.name;s.el('#delete-login').value='account1';s.el('#delete-staff-understood').checked=true;await s.el('#delete-staff-form').onsubmit({preventDefault(){}});assert.equal(s.calls[0][2],'account1');assert.equal(vm.runInContext('staff.length',s.ctx),2);assert(s.el('#delete-staff-dialog').open);assert(s.el('#delete-staff-status').textContent.includes('拒否'));assert(!s.el('#delete-staff-submit').disabled);
 console.log('PASS: admin-only button, employee deletion and non-admin denial, unknown type exclusion, administrator account exclusion, name confirmation, precise record removal, optional login removal, server rejection preserves data');
})().catch(error=>{console.error(error);process.exitCode=1;});
