"""
The SMOG tutorial: what is said, and what happens on screen while it is said.

Each beat is `await d.say('key')`, then the on-screen steps, then `await d.wait()` so the line can finish.
The narration text is in LINES below; make_tutorial.py voices it and turns it into captions.
"""
from __future__ import annotations

import datetime as dt
import secrets
import string

ADMIN = 'smackay'                      # Steven Mackay, Administrator: sees every module

COMPANY = 'Catoctin Ridge Aggregates LLC'
FEIN = '52-4817390'
SITE = 'Catoctin Ridge Stone Quarry'
ROLE_NAME, ROLE_CODE = 'Western Field Inspector', 'WEST_INSPECTOR'
NEW_USER = {'name': 'Jordan Ellis', 'user': 'jellis', 'email': 'jellis@smog.gov', 'title': 'Field Inspector'}
HISTORY_PERMIT = '16-SP-0013'          # a demo site with three permit terms (new, renewal, renewal)

CHAPTERS = {
    1: 'Reset your password',
    2: 'Licenses, permits, fees and violations',
    3: 'The permit clock and permit history',
    4: 'Managing roles',
    5: 'Managing users',
    6: 'The audit log',
}

LINES = {
    'intro': "Welcome to SMOG, the Surface Mining, Oil and Gas System. This tutorial walks through the work of the "
             "mining program, from resetting a password and entering records to the administration tools.",
    'login': "This is the sign-in screen. Behind the form, an animated quarry shows what surface mining looks like: "
             "benches cut into the pit walls, an excavator loading haul trucks, and a plant crushing the stone. "
             "We'll work as Steven Mackay, an administrator, so every module is available.",

    # 1. Reset password
    'reset1': "Let's start with a forgotten password. On the sign-in screen, select Forgot your password, "
              "and enter your user name.",
    'reset2': "SMOG e-mails a one-time reset code to the address on file. For security, the message is the same "
              "whether or not the account exists, so no one can use this screen to discover user names.",
    'reset3': "Enter the reset code from the e-mail. Then choose a new password of at least twelve characters. "
              "It can't contain your user name. Type it a second time to confirm.",
    'reset4': "The password is changed, and SMOG e-mails a notice so you'd know if someone else did it. "
              "Now sign in with the new password.",
    'reset5': "Signing in takes two steps. After the password, SMOG e-mails a one-time sign-in code. "
              "Enter it to finish signing in.",
    'dash': "This is the executive dashboard. It shows the key figures, the permit and license application queues, "
            "and items that need attention, such as past-due violations. The menu on the left opens each module.",

    # 2. Data entry
    'lic1': "First, a new mining operator license. Open Licenses, and choose New license application.",
    'lic2': "Enter the company name. A company gives its federal employer I D. A sole proprietor gives a Social "
            "Security number instead, which SMOG encrypts and keeps masked.",
    'lic3': "Create the application. SMOG assigns a control number, and the license starts at the Submission step. "
            "The step bar at the top shows where it is in the workflow.",
    'lic4': "To move it forward, add an optional comment and advance it to the next step. "
            "Every move is recorded in the license's workflow history.",
    'per1': "Next, a permit for one mine site. Open Permits, then New permit application.",
    'per2': "Name the site, and enter the date the application arrived, the permit type and the county. "
            "Link it to the operator's license, and assign a reviewer.",
    'per3': "Add the site details: the N P D E S number, the permitted acreage, the bond rate per acre, "
            "and the site's coordinates. This quarry will need blasting.",
    'per4': "Create the permit application. The permit number comes later, at the FY ID Generation step. "
            "Bond verification compares the bond this site needs with the coverage on file.",
    'fin1': "Now the financials. Open Financials and Bonds. The bond register lists every bond with its status, "
            "coverage and any replacement deadline. Below it is the receipt ledger.",
    'fin2': "To record the permit application fee, choose Record a receipt. "
            "Pick the receipt type, and enter the amount.",
    'fin3': "Link the receipt to the permit. Find permit searches by permit number, site name or NPDES number.",
    'fin4': "Post the receipt to the ledger. It's added with a receipt number, linked to the permit, and counted "
            "in this fiscal year's receipts.",
    'nov1': "Next, a notice of violation. Open Compliance and Enforcement, and choose Issue a notice.",
    'nov2': "Find the permit, and describe the violation. Then set the penalty and the date compliance is due.",
    'nov3': "Issue the notice. SMOG numbers it for you. Open notices are tracked until an inspector verifies "
            "compliance, and past-due notices appear on the dashboard.",

    # 3. Clock and history
    'clk1': "Review times are measured in days. When an application is waiting on the applicant, staff pause "
            "the clock. Open the permit, and expand Workflow actions.",
    'clk2': "Enter the reason, and pause the workflow. The application shows as Paused, and paused days are left "
            "out of its turnaround time.",
    'clk3': "When the applicant responds, restart the workflow. The clock picks up where it left off.",
    'clk4': "Pause and restart history lists every pause: who paused it, why, when it restarted, "
            "and how many days it lasted.",
    'clk5': "Back on the permit, the application is complete, so we'll advance it to Staff Review "
            "with a comment for the record.",
    'clk6': "The Workflow history tab shows every step, pause and restart, with who did it and when.",
    'hist1': "Permits are renewed every five years, and each renewal is a new term. "
             "Let's find a site that has been renewed twice.",
    'hist2': "Permit history shows every term of the site together: the active renewal, and the earlier terms it "
             "superseded, each with its dates and licensee.",

    # 4. Roles
    'role1': "Now the administration tools. Roles decide what people can do. The role matrix shows each role at a "
             "glance: read, create, update and delete in each module, plus special rights such as approving, "
             "and revealing Social Security numbers.",
    'role2': "Let's create a role for field inspectors in Western Maryland. Give it a name, a short code, "
             "and a description.",
    'role3': "Choose its permissions. These inspectors can read records, and create and update compliance records.",
    'role4': "A role can also be limited to certain counties. This one sees only Allegany, Garrett and "
             "Washington counties. Save the role.",

    # 5. Users
    'usr1': "People's accounts are on the Users screen. Search by name, or filter by role or account status. "
            "Each account shows its role, and whether it's active or locked out.",
    'usr2': "To add someone, choose New user. Enter their full name, a user name, and the e-mail address "
            "that will receive their sign-in codes.",
    'usr3': "Give them the role we just made, and an initial password. Then save the user.",
    'usr4': "From the list you can open an account to change its role or turn it off, reset its password, "
            "or end its sessions so it must sign in again.",

    # 6. Audit
    'aud1': "Finally, the audit log. Every sign-in, every record change, and every reveal of a Social Security "
            "number is recorded.",
    'aud2': "Filter by user to see what one person did. Here is this whole session: the password reset, "
            "the sign-in, and each record we created.",
    'aud3': "Unusual activity looks for patterns worth a closer look, such as repeated failed sign-ins, "
            "or many records read in one day, over the period you choose.",

    'outro': "That's the tour. You reset a password, entered a license, a permit, a fee and a notice of violation, "
             "paused and restarted the permit clock, reviewed permit history, and managed roles, users and the "
             "audit log. Thanks for watching.",
}


def today() -> dt.date:
    return dt.date.today()


def new_password() -> str:
    alphabet = string.ascii_letters + string.digits
    return 'Quarry-' + ''.join(secrets.choice(alphabet) for _ in range(12)) + '!'


# ---------------------------------------------------------------------------------------------------------------
async def sign_in(d, user: str, password: str, narrate: bool) -> None:
    p = d.page
    if '/Account/Login' not in p.url:
        await d.goto('/Account/Login')
    await d.type(p.locator('#UserName'), user)
    await d.type(p.locator('#Password'), password, delay=35)
    mark = d.server.mark()
    await d.click(p.get_by_role('button', name='Continue'), wait_nav=True)
    if narrate:
        await d.say('reset5')
    code = await d.server.code('one-time', mark)
    await d.type(p.locator('#Code'), code, delay=140)
    await d.click(p.get_by_role('button', name='Verify and sign in'), wait_nav=True)
    if narrate:
        await d.wait()


async def menu(d, name: str) -> None:
    nav = d.page.locator('nav').get_by_role('link', name=name, exact=True).first
    await d.click(nav, wait_nav=True)


# ---------------------------------------------------------------------------------------------------------------
async def intro(d) -> None:
    await d.title_card('Tutorial', 'Surface Mining, Oil &amp; Gas System',
                       'A guided tour of SMOG for mining program staff.',
                       '<ol>' + ''.join(f'<li>{t}</li>' for t in CHAPTERS.values()) + '</ol>')
    await d.pause(0.8)
    await d.line('intro', pad=0.8)
    await d.goto('/Account/Login')
    await d.page.wait_for_selector('.smog-quarry--ready', timeout=20000)
    await d.say('login')
    await d.pause(2)
    await d.point(d.page.locator('#UserName'), ms=1200)
    await d.wait(0.6)


async def ch1_reset(d) -> None:
    p = d.page
    await d.chapter(1, CHAPTERS[1])
    await d.say('reset1')
    await d.click(p.get_by_role('link', name='Forgot your password?'), wait_nav=True)
    await d.type(p.locator('#UserName'), ADMIN)
    await d.wait()
    mark = d.server.mark()
    await d.say('reset2')
    await d.click(p.get_by_role('button', name='Send reset code'), wait_nav=True)
    code = await d.server.code('password reset', mark)
    await d.pause(1.5)
    await d.point(p.locator('#Code'))
    await d.wait()
    password = new_password()
    await d.say('reset3')
    await d.type(p.locator('#Code'), code, delay=140)
    await d.type(p.locator('#NewPassword'), password, delay=40)
    await d.type(p.locator('#ConfirmPassword'), password, delay=40)
    await d.wait(0.2)
    await d.click(p.get_by_role('button', name='Reset password'), wait_nav=True)
    if '/Account/Login' not in p.url:
        raise RuntimeError('Password reset did not finish: ' + p.url)
    d.save_password(ADMIN, password)               # keep Demo-sign-ins.json correct
    await d.say('reset4')
    await d.pause(1.2)
    await d.wait(0.2)
    await sign_in(d, ADMIN, password, narrate=True)
    await d.say('dash')
    await d.pause(3)
    await d.scroll_by(420)
    await d.pause(1.5)
    await d.point(p.locator('nav').get_by_role('link', name='Permits', exact=True))
    await d.scroll_by(-420)
    await d.wait()


async def ch2_records(d) -> None:
    p = d.page
    await d.chapter(2, CHAPTERS[2])
    # license
    await d.say('lic1')
    await menu(d, 'Licenses')
    await d.click(p.get_by_role('link', name='New license application'), wait_nav=True)
    await d.wait()
    await d.say('lic2')
    await d.type(p.locator('#CompanyName'), COMPANY)
    await d.type(p.locator('#FederalTaxId'), FEIN, delay=80)
    await d.point(p.locator('#LicenseeSsn'))
    await d.wait()
    await d.say('lic3')
    await d.click(p.get_by_role('button', name='Create license application'), wait_nav=True)
    await d.pause(1)
    await d.point(p.locator('.smog-stepper, ol').first)
    await d.wait()
    await d.say('lic4')
    adv = p.locator('form[action*="/Advance"]').first
    await d.type(adv.locator('input[name="comment"], textarea[name="comment"]').first, 'Application and fee received.')
    await d.click(adv.locator('button[type=submit]').first, wait_nav=True)
    await d.pause(1)
    await d.wait()

    # permit
    await d.say('per1')
    await menu(d, 'Permits')
    await d.click(p.get_by_role('link', name='New permit application'), wait_nav=True)
    await d.wait()
    await d.say('per2')
    await d.type(p.locator('#CommonName'), SITE)
    await d.fill_date(p.locator('#ApplicationReceivedDate'), today().isoformat())
    await d.choose(p.locator('#PermitTypeCode'), value='SP')
    await d.choose(p.locator('#CountyId'), label='Frederick County')
    lic_value = await p.locator('#LicenseId option').evaluate_all(
        '(opts, name) => (opts.find(o => o.text.includes(name)) || opts.find(o => o.value)).value', COMPANY)
    await d.choose(p.locator('#LicenseId'), value=lic_value)
    await d.choose(p.locator('#ReviewerAppUserId'), label='Reviewer')
    await d.wait()
    await d.say('per3')
    await d.type(p.locator('#NpdesNumber'), 'MDG499120', delay=60)
    await d.type(p.locator('#SicCode'), '1422', delay=80)
    await d.type(p.locator('#Acreage'), '86.5', delay=90)
    await d.type(p.locator('#BondRatePerAcre'), '1500', delay=90)
    await d.type(p.locator('#Latitude'), '39.5512', delay=60)
    await d.type(p.locator('#Longitude'), '-77.4203', delay=60)
    await d.tick('BlastingRequired', True)
    await d.wait()
    await d.say('per4')
    await d.click(p.get_by_role('button', name='Create permit application'), wait_nav=True)
    d.state['permit_url'] = p.url
    await d.pause(1.5)
    await d.point(p.get_by_text('Bond verification').first)
    await d.wait()

    # receipt
    await d.say('fin1')
    await menu(d, 'Financials & Bonds')
    await d.pause(2.5)
    await d.point(p.locator('table').first)
    await d.wait()
    await d.say('fin2')
    await d.click(p.get_by_role('link', name='Record a receipt'))
    await d.pause(1)
    await d.choose(p.locator('#ReceiptTypeCode'), value='PERMIT_APP')
    await d.type(p.locator('#Amount'), '750', delay=110)
    await d.wait()
    await d.say('fin3')
    picker = p.locator('smog-receipt-picker[data-kind="permit"]')
    await d.click(picker.get_by_role('button', name='Find permit'))
    await d.type(p.locator('#receipt-permit-search'), 'Catoctin Ridge', clear=True)
    match = picker.locator('.smog-record-dialog__match').first
    await match.wait_for(state='visible', timeout=15000)
    await d.pause(0.8)
    await d.click(match)
    await d.type(p.locator('#Notes'), 'New surface mine permit application fee.', delay=35)
    await d.wait()
    await d.say('fin4')
    await d.click(p.get_by_role('button', name='Post receipt to ledger'), wait_nav=True)
    await d.pause(1)
    ledger = p.locator('#ledger-heading')
    if await ledger.count():
        await d.scroll_to(ledger)
    await d.point(p.get_by_text(SITE).first)
    await d.wait()

    # notice of violation
    await d.say('nov1')
    await menu(d, 'Compliance & Enforcement')
    await d.click(p.get_by_role('link', name='Issue a notice'), wait_nav=True)
    await d.wait()
    await d.say('nov2')
    picker = p.locator('smog-receipt-picker[data-kind="permit"]')
    await d.click(picker.get_by_role('button', name='Find permit'))
    await d.type(p.locator('#receipt-permit-search'), 'Catoctin Ridge')
    match = picker.locator('.smog-record-dialog__match').first
    await match.wait_for(state='visible', timeout=15000)
    await d.pause(0.6)
    await d.click(match)
    await d.type(p.locator('#Reason'), 'Site clearing and access road work began before the permit was issued. '
                 'Stop work and stabilize the disturbed area with silt fence.', delay=22)
    await d.type(p.locator('#PenaltyAmount'), '2500', delay=110)
    await d.fill_date(p.locator('#DueDate'), (today() + dt.timedelta(days=30)).isoformat())
    await d.wait()
    await d.say('nov3')
    await d.click(p.get_by_role('button', name='Issue notice'), wait_nav=True)
    await d.pause(1.2)
    await d.point(p.get_by_text(SITE).first)
    await d.wait()


async def ch3_clock(d) -> None:
    p = d.page
    await d.chapter(3, CHAPTERS[3])
    await d.say('clk1')
    if 'permit_url' in d.state:
        await d.page.goto(d.state['permit_url'])
    else:  # chapter 2 was skipped (a partial test run): use any permit still at the Submission step
        await menu(d, 'Permits')
        await p.locator('#permit-status').select_option('SUB')
        await p.locator('form', has=p.locator('#permit-status')).get_by_role('button', name='Apply filters').click()
        await d.settle()
        await d.click(p.locator('table a[href*="/Permits/Details/"]').first, wait_nav=True)
    await d.settle()
    summary = p.locator('summary', has_text='Workflow actions')
    await d.click(summary)
    await d.wait()
    await d.say('clk2')
    await d.type(p.locator('#workflow-pause-reason'),
                 "Waiting for the applicant's revised reclamation plan.", delay=30)
    await d.click(p.get_by_role('button', name='Pause workflow'), wait_nav=True)
    await d.pause(1)
    await d.point(p.get_by_text('Days paused').first)
    await d.wait()
    await d.say('clk3')
    await d.click(p.locator('summary', has_text='Workflow actions'))
    await d.click(p.get_by_role('button', name='Restart workflow'), wait_nav=True)
    await d.pause(1)
    await d.wait()
    await d.say('clk4')
    await d.click(p.get_by_role('link', name='Pause and restart history'), wait_nav=True)
    await d.pause(1.5)
    await d.point(p.locator('table').first)
    await d.wait()
    await d.say('clk5')
    await d.click(p.get_by_role('link', name='Back to application'), wait_nav=True)
    adv = p.locator('form[action*="/Advance"]').first
    await d.type(adv.locator('input[name="comment"], textarea[name="comment"]').first,
                 'Revised plan received. Ready for technical review.', delay=30)
    await d.click(adv.locator('button[type=submit]').first, wait_nav=True)
    await d.pause(1)
    await d.wait()
    await d.say('clk6')
    await d.click(p.locator('#permit-tabs').get_by_role('link', name='Workflow history'))
    await d.settle()
    await d.pause(1)
    await d.scroll_to(p.locator('#permit-tabs'), block='start')
    await d.wait()

    await d.say('hist1')
    search = p.get_by_role('combobox', name='Search all records')
    if not await search.count():
        search = p.locator('header input[type=search], input[name=q]').first
    await d.type(search, HISTORY_PERMIT, delay=90)
    await d.pause(1)
    await search.press('Enter')
    await d.settle()
    result = p.locator('main a', has_text='Clay Pit').first
    await d.click(result, wait_nav=True)
    await d.wait()
    await d.say('hist2')
    await d.click(p.get_by_role('link', name='Permit history'), wait_nav=True)
    await d.pause(2)
    await d.scroll_by(380)
    await d.pause(2)
    await d.wait()


async def ch4_roles(d) -> None:
    p = d.page
    await d.chapter(4, CHAPTERS[4])
    await d.say('role1')
    await menu(d, 'Roles')
    await d.pause(2)
    await d.point(p.locator('table').first)
    await d.scroll_by(300)
    await d.pause(1.5)
    await d.scroll_by(-300)
    await d.wait()
    await d.say('role2')
    await d.click(p.get_by_role('link', name='New role'), wait_nav=True)
    await d.type(p.locator('#RoleName'), ROLE_NAME)
    await d.type(p.locator('#RoleCode'), ROLE_CODE, delay=60)
    await d.type(p.locator('#RoleDescription'), 'Inspectors for Allegany, Garrett and Washington counties. '
                 'They read records and write violation notices.', delay=22)
    await d.wait()
    await d.say('role3')
    for perm in ('perm-read', 'perm-compliance', 'perm-compliance.insert', 'perm-compliance.update'):
        await d.tick(perm, True)
    await d.wait()
    await d.say('role4')
    await d.tick('scope-list', True)
    for county in ('county-1', 'county-11', 'county-21'):
        await d.tick(county, True)
    await d.click(p.get_by_role('button', name='Save role'), wait_nav=True)
    await d.pause(1.5)
    found = p.get_by_text(ROLE_NAME).first
    if await found.count():
        await d.point(found)
    await d.wait()


async def ch5_users(d) -> None:
    p = d.page
    await d.chapter(5, CHAPTERS[5])
    await d.say('usr1')
    await menu(d, 'Users')
    await d.pause(1.5)
    await d.point(p.locator('#users-role'))
    await d.point(p.locator('#users-status'))
    await d.point(p.locator('table').first)
    await d.wait()
    await d.say('usr2')
    await d.click(p.get_by_role('link', name='New user'), wait_nav=True)
    await d.type(p.locator('#DisplayName'), NEW_USER['name'])
    await d.type(p.locator('#UserName'), NEW_USER['user'], delay=80)
    await d.type(p.locator('#Email'), NEW_USER['email'], delay=50)
    await d.type(p.locator('#JobTitle'), NEW_USER['title'])
    await d.wait()
    await d.say('usr3')
    await d.choose(p.locator('#RoleCode'), value=ROLE_CODE)
    await d.tick('IsActive', True)
    password = new_password()
    await d.type(p.locator('#NewPassword'), password, delay=40)
    await d.click(p.get_by_role('button', name='Save user'), wait_nav=True)
    d.save_password(NEW_USER['user'], password, ROLE_CODE)
    await d.pause(1.2)
    await d.wait()
    await d.say('usr4')
    row = p.locator('tr', has_text=NEW_USER['name']).first
    if await row.count():
        await d.point(row.get_by_role('link', name=NEW_USER['name'], exact=True).first)
        await d.point(row.get_by_role('link', name=f"Reset password for {NEW_USER['name']}").first)
    await d.wait()


async def ch6_audit(d) -> None:
    p = d.page
    await d.chapter(6, CHAPTERS[6])
    await d.say('aud1')
    await menu(d, 'Audit Log')
    await d.pause(2)
    await d.point(p.locator('table').first)
    await d.wait()
    await d.say('aud2')
    await d.type(p.locator('#audit-user'), ADMIN, delay=80)
    await d.click(p.locator('form', has=p.locator('#audit-user')).get_by_role('button', name='Apply filters'),
                  wait_nav=True)
    await d.pause(1.5)
    await d.scroll_to(p.locator('#activity-heading'))
    await d.pause(2)
    await d.scroll_by(350)
    await d.wait()
    await d.say('aud3')
    await d.scroll_to(p.locator('#unusual-heading'))
    await d.choose(p.locator('#unusual-days'), value='30')
    await d.click(p.get_by_role('button', name='Update findings'), wait_nav=True)
    await d.pause(1)
    await d.scroll_to(p.locator('#unusual-heading'))
    await d.wait()


async def outro(d) -> None:
    import time
    d.state['outro_at'] = time.time()
    await d.title_card('Thank you', 'That’s the tour',
                       'Reset a password · Licenses, permits, fees and NOVs · The permit clock and history '
                       '· Roles · Users · The audit log', '')
    await d.line('outro', pad=1.5)


async def run(d, only: set[int] | None) -> None:
    steps = {1: ch1_reset, 2: ch2_records, 3: ch3_clock, 4: ch4_roles, 5: ch5_users, 6: ch6_audit}
    if only is None:
        await intro(d)
    elif 1 not in only:
        await sign_in(d, ADMIN, d.password(ADMIN), narrate=False)
    for n, step in steps.items():
        if only is None or n in only:
            await step(d)
    if only is None:
        await outro(d)
