//
//  LegalContent.swift
//  Volee
//
//  Verbatim text of the legal documents authored by counsel, lifted from
//  the source-of-truth markdown files at docs/legal/*.md. Kept in this
//  separate file (rather than inline in LegalView.swift) so the
//  view file stays readable and the legal text is straightforward to
//  diff when counsel sends an update.
//
//  PROCESS for updating:
//    1. Replace the .md file in docs/legal/.
//    2. Paste the new text verbatim into the matching constant below.
//    3. Bump `LegalDocument.lastUpdated` in LegalView.swift.
//    4. If the canonical hosted URL changes, update
//       `LegalDocument.canonicalURL` too.
//
//  Do NOT edit / reformat / paraphrase the legal text - it's reviewed
//  by counsel and must match the canonical version word-for-word.
//

import Foundation

enum LegalContent {

    /// Volee Application End User License Agreement.
    /// Source: docs/legal/eula.md (Volee, LLC).
    static let eula: String = """
VOLEE APPLICATION END USER LICENSE AGREEMENT
This Volee Application End User License Agreement (this “Agreement”) is a binding agreement between you (“End User,” “You,” or “Your”) and Volee, LLC (“Volee”). This Agreement governs your use of the Volee application (including all related documentation, the “Application”). The Application is licensed, not sold, to You.
BY USING THE APPLICATION, YOU (A) ACKNOWLEDGE THAT YOU HAVE READ AND UNDERSTAND THIS AGREEMENT; (B) REPRESENT THAT YOU ARE 18 YEARS OF AGE OR OLDER; AND (C) ACCEPT THIS AGREEMENT AND AGREE THAT YOU ARE LEGALLY BOUND BY ITS TERMS. IF YOU DO NOT AGREE TO THESE TERMS, DO NOT USE THE APPLICATION AND DELETE IT FROM YOUR DEVICE.
VOLEE MAY REVISE AND UPDATE THE TERMS OF THIS AGREEMENT FROM TIME TO TIME IN ITS SOLE DISCRETION. YOUR CONTINUED USE OF THE APPLICATION FOLLOWING THE POSTING OR OTHER PROVISION OF REVISED OR UPDATED TERMS MEANS THAT YOU ACCEPT AND AGREE TO THE CHANGES. YOU ARE EXPECTED TO CHECK THIS PAGE FROM TIME TO TIME SO YOU ARE AWARE OF ANY REVISIONS AND UPDATES, AS THEY ARE BINDING ON YOU.
\t•\tLicense Grant; Use Requirements.
\t•\tLicense Grant. Subject to the terms of this Agreement, Volee grants You a limited, non-exclusive, revocable, non-sublicensable, and nontransferable license in the Territory (defined below) to download, install, and use the Application for your personal, non-commercial use on a device, such as a mobile device, tablet, or computer, owned or otherwise controlled by You (“Device”) strictly in accordance with the Application’s documentation.
\t•\tUse Requirements. You agree that You will: (i) comply with the terms of this Agreement and with all applicable laws, including, without limitation, privacy laws, intellectual property laws, anti-spam laws, export control laws, laws governing the content shared, and other applicable laws and regulatory requirements; (ii) provide accurate contact and identity information to Volee and keep it updated; and (iii) use the Application in a professional manner.
\t•\tReservation of Rights and License Restrictions. You acknowledge and agree that other than the license granted to You herein, You shall have no other right in and to the Application and all rights and licenses in and to the Application not expressly granted to You herein are hereby reserved by Volee. Without limiting the generality of the foregoing, except as may be expressly permitted by applicable law, You shall not:
\t•\tcopy the Application;
\t•\tmodify, translate, adapt, or otherwise create derivative works or improvements, whether or not patentable, of the Application;
\t•\treverse engineer, disassemble, decompile, decode, or otherwise attempt to derive or gain access to the source code of the Application or any part thereof;
\t•\tremove, delete, alter, or obscure any trademark or any copyright, trademark, patent, or other intellectual property or proprietary rights notices from the Application, including any copy thereof;
\t•\trent, lease, lend, sell, sublicense, assign, distribute, publish, transfer, or otherwise make available the Application, or any feature or functionality of the Application, to any third party for any reason, including by making the Application available on a network where it is capable of being accessed by more than one Device or device at any time;
\t•\tuse any robot, spider, or other automatic device, process, or means to access the Application for any purpose, including monitoring or copying any of the material on the Application;
\t•\tuse any manual process to monitor or copy any of the material on the Application, or for any other purpose not expressly authorized in this Agreement, without Volee’s prior written consent;
\t•\tframe, mirror, or otherwise incorporate the Application or any portion of the Application as part of any other mobile application, website, or service;
\t•\tuse the Application in any manner that could disable, overburden, damage, or impair the Application or interfere with any other party’s use of the Application;
\t•\tremove, disable, circumvent, or otherwise create or implement any workaround to any copy protection, rights management, or security features in or protecting the Application;
\t•\tengage in inauthentic commercial behaviors, such as by operating spam, false, or impersonation accounts;
\t•\tengage in activities or behaviors that violate the rights or safety of others or engage in any unlawful or unsafe behavior (including, without limitation, bullying, harassing, intimidation, abuse, stalking, discrimination, or inappropriateness);
\t•\tpost (or otherwise share) anything that contains software viruses, worms, or any other harmful code; or
\t•\tsubmit appeals, reports, notices, or complaints which are unfounded.
\t•\tMinor Participation. The Application may comprise certain features, functionality, or services intended to benefit youth under the age of 18 (“Minors”), such as the ability to schedule matches for Minors (collectively, the “Minor Features”). Any access to or use of any Minor Features must be undertaken solely by You on a Minors’ behalf. For avoidance of doubt, Minors are not permitted to access and use the Application or any Minor Features thereof, including through a profile, either independently or under the supervision of You.
\t•\tGeographic Restrictions. The Application is provided for access and use only by persons located in the United States (the “Territory”). Volee makes no claims that the Application or any of its content is accessible or appropriate outside of the United States, and You acknowledge that You shall not (and may not be able to) access any of the Application outside of the United States. Access to the Application may not be legal by certain persons or in certain countries.
\t•\tYour Account. To access certain features, functionality, and services, You may be required to create an account. As an account holder, You agree to: (a) protect against wrongful access to your account (e.g., use a strong password and keep it confidential); (b) not share or transfer your account or any part of it; (c) be responsible for maintaining the confidentiality of your account credentials; and (d) be responsible for anything that happens through your account. You agree to notify Volee immediately of any unauthorized use or suspected breach of security.
\t•\tPayment. If You buy any of Volee’s paid features, functionality, or services (“Paid Services”), You agree to pay Volee the applicable fees and taxes. Failure to pay these fees or any other breach of this Agreement will result in the termination of the Paid Services or your right to use the Application or any services offered in connection therewith. You agree that:
\t•\tVolee may store and continue billing Your payment method (e.g., credit card), even after it has expired, to avoid interruptions in Your Paid Services and to use it to pay for other services You may buy. If Your primary payment method fails, Volee may automatically charge a secondary payment method, if You have provided one. You may update or change your payment method.
\t•\tIf You purchase a subscription, Your payment method automatically will be charged at the start of each subscription period for the fees and taxes applicable to that period. To avoid future charges, cancel before the renewal date. If you subscribe to a paid plan, billing is handled by Apple. We receive transaction confirmation from Apple but do not see or store your payment card details.
\t•\tVolee may modify its prices effective prospectively upon reasonable notice to the extent allowed under the law.
\t•\tVolee may calculate taxes payable by You based on the billing information that You provide.
ALL PAYMENTS AND PURCHASES MADE THROUGH THE APPLICATION ARE FINAL AND NON-REFUNDABLE UNLESS OTHERWISE REQUIRED BY APPLICABLE LAW.
\t•\tCollection and Use of Your Personal Information. You acknowledge that when You download, install, or use the Application, Volee may collect information, including through automatic means (including, for example, cookies and web beacons), about Your Device and about Your use of the Application (“Device and Use Information”). You also may be required to provide certain personal information about Yourself as a condition to downloading, installing, or using the Application or certain of its features or functionality (together, the foregoing personal information and the Device and Use Information, “Personal Information”). All Personal Information Volee collects through or in connection with this Application is subject to its Privacy Policy found at https://www.notion.so/Volee-Privacy-Policy-360679596cda80e1ae4ed6aca1d39c22. By downloading, installing, using, and providing information to or through this Application, You acknowledge that You have read the Privacy Policy and consent to all actions taken by Volee with respect to Your Personal Information in compliance with the Privacy Policy.
\t•\tIntellectual Property.
\t•\tOwnership of the Application. You acknowledge and agree that the Application is provided under license, and not sold, to You. You do not acquire any ownership interest in the Application under this Agreement, or any other rights thereto other than to use the Application in accordance with the license granted, and subject to all terms, conditions, and restrictions, under this Agreement. Volee reserves and shall retain its entire right, title, and interest in and to the Application (including any and all improvements, derivatives, enhancements, or modifications relating to it), including all copyrights, trademarks, and other intellectual property rights therein or relating thereto.
\t•\tFeedback. If You send or transmit any communication or materials to Volee relating to feedback, modifications, enhancements, ideas, new features or functionality, or the like to the Application, whether originated by You or otherwise (“Feedback”), Volee is free to use such Feedback irrespective of any other obligations. All Feedback is and will be treated as non-confidential. You hereby assign to Volee all right, title, and interest in, and Volee is free to use, without any attribution or compensation to You, any ideas, know-how, concepts, techniques, or other intellectual property rights contained in the Feedback, for any purpose whatsoever, although Volee is not required to use any Feedback.
\t•\tYour Content. Your content includes content You create, upload, publish, display, transmit, or generate within the Application, including messages and posts and other information you provide to Volee (“Your Content”). As between You and Volee, You own Your Content. You represent and warrant that You have, and will continue to have, all necessary rights in and to Your Content, including licenses, consents, and permissions necessary to create, upload, publish, display, transmit, or generate Your Content on the Application. By creating, inputting, publishing, or otherwise providing Your Content on or to the Application, You grant Volee and its successors and assigns the non-exclusive, irrevocable, perpetual, assignable, sub-licensable, worldwide, and royalty-free right to use, access, reproduce, modify, perform, display, distribute, share, download, adapt, make derivative works of, and otherwise disclose to third parties Your Content for the purposes of operating, improving, and providing the Application and developing the Application.
\t•\tStandards for Your Content; Removal or Restriction of Your Content.
\t•\tStandards. These standards apply to any and all of Your Content. Your Content must in its entirety comply with all applicable federal, state, and local laws and regulations. Without limiting the foregoing, Your Content must not:
\t•\tContain any material that is defamatory, obscene, indecent, abusive, offensive, harassing, violent, hateful, inflammatory, false, or otherwise objectionable.
\t•\tPromote sexually explicit or pornographic material, violence, or discrimination based on race, sex, religion, nationality, disability, sexual orientation, or age.
\t•\tInfringe any patent, trademark, trade secret, copyright, or other intellectual property or other rights of any other person.
\t•\tViolate the legal rights (including the rights of publicity and privacy) of others or contain any material that could give rise to any civil or criminal liability under applicable laws or regulations or that otherwise may be in conflict with this Agreement or the Privacy Policy.
\t•\tBe likely to deceive any person.
\t•\tPromote any illegal activity, or advocate, promote, or assist any unlawful act.
\t•\tCause annoyance, inconvenience, or needless anxiety or be likely to upset, embarrass, alarm, or annoy any other person.
\t•\tImpersonate any person or misrepresent your identity or affiliation with any person or organization.
\t•\tInvolve commercial activities or sales, such as contests, sweepstakes, and other sales promotions, barter, or advertising.
\t•\tGive the impression that it emanates from or is endorsed by Volee or any other person or entity, if this is not the case.
\t•\tRemoval or Restriction of Your Content. Volee may remove or restrict access to any of Your Content, whether public or private, for any reason, including, without limitation, if (i) it violates this Agreement; (ii) it may cause harm to, or violate the rights of, Volee’s users, Volee, Volee’s affiliates, or other third parties; (iii) could create liability for Volee; or (iv) Volee is required to do so to comply with a legal requirement or court order, or is permitted to do so by law. Volee has the right to cooperate fully with any law enforcement authorities or court order requesting or directing Volee to disclose the identity or other information of You or anyone posting any materials on or through the Application. YOU WAIVE AND HOLD HARMLESS VOLEE FROM ANY CLAIMS RESULTING FROM ANY ACTION TAKEN BY VOLEE DURING, OR TAKEN AS A CONSEQUENCE OF, INVESTIGATIONS BY EITHER VOLEE OR LAW ENFORCEMENT AUTHORITIES.
You agree that Volee can use automated tools and human moderators to review Your Content to identify, detect, and enforce potential or actual violations of this Agreement and to keep Volee’s community safe and prevent harmful or illegal conduct on the Application. However, Volee may not be able to review Your Content before it is inputted, uploaded, published, or otherwise provided on to the Application and cannot ensure prompt removal of objectionable material after it has been posted. Accordingly, Volee assumes no liability for any action or inaction regarding transmissions, communications, or content provided by any user or third party. Volee has no liability or responsibility to anyone for performance or nonperformance of the activities described in this section.
\t•\tUpdates and Upgrades. Volee may from time to time in its sole discretion develop and provide Application updates, which may include upgrades, bug fixes, patches, other error corrections, and/or new features (collectively, including related documentation, “Updates”). Updates may also modify or delete in their entirety certain features and functionality. You agree that Volee has no obligation to provide any Updates or to continue to provide or enable any particular features or functionality. Based on your Device settings, when your Device is connected to the internet either: (a) the Application will automatically download and install all available Updates or (b) You may receive notice of or be prompted to download and install available Updates. You shall promptly download and install all Updates and acknowledge and agree that the Application or portions thereof may not properly operate should You fail to do so. You further agree that all Updates will be deemed part of the Application and be subject to all terms and conditions of this Agreement.  Failure to promptly download and install Updates may result in the termination of your right to use the Application or access services provided in connection therewith, in Volee’s sole discretion.
\t•\tThird-Party Materials. The Application may display, include, or make available third-party content (including data, information, applications, and other products, services, and/or materials) or provide links to third-party websites or services, including through third-party advertising (“Third-Party Materials”). You acknowledge and agree that Volee is not responsible for Third-Party Materials, including their accuracy, completeness, timeliness, validity, copyright compliance, legality, decency, quality, or any other aspect thereof. Volee does not assume and will not have any liability or responsibility to You or any other person or entity for any Third-Party Materials. Third-Party Materials and links thereto are provided solely as a convenience to You, and You access and use them entirely at Your own risk and subject to such third parties’ terms and conditions.
\t•\tTerm and Termination.
\t•\tThe term of Agreement commences when You download the Application and will continue in effect until terminated by You or Volee as set forth in this Section 12.
\t•\tYou may terminate this Agreement by deleting the Application and all copies thereof from your Device.
\t•\tVolee may terminate this Agreement at any time without notice if it ceases to support the Application, which Volee may do in its sole discretion. In addition, this Agreement will terminate immediately and automatically without any notice if You violate any of the terms and conditions of this Agreement.
\t•\tUpon termination of this Agreement, (i) all rights granted to You under this Agreement will also terminate and (ii) You must cease all use of the Application and delete all copies of the Application from your Device. Upon termination of this Agreement, Volee, in its sole discretion, may disable or permanently terminate or delete Your account and access to the Application.
\t•\tTermination will not limit any of Volee’s rights or remedies at law or in equity.
\t•\tDisclaimer of Warranties. THE APPLICATION IS PROVIDED TO END USER “AS IS” AND WITH ALL FAULTS AND DEFECTS WITHOUT WARRANTY OF ANY KIND. TO THE MAXIMUM EXTENT PERMITTED UNDER APPLICABLE LAW, VOLEE EXPRESSLY DISCLAIMS ALL WARRANTIES, WHETHER EXPRESS, IMPLIED, STATUTORY, OR OTHERWISE, WITH RESPECT TO THE APPLICATION, INCLUDING ALL IMPLIED WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE, TITLE, AND NON-INFRINGEMENT, AND WARRANTIES THAT MAY ARISE OUT OF COURSE OF DEALING, COURSE OF PERFORMANCE, USAGE, OR TRADE PRACTICE. WITHOUT LIMITATION TO THE FOREGOING, VOLEE PROVIDES NO WARRANTY OR UNDERTAKING, AND MAKES NO REPRESENTATION OF ANY KIND THAT THE APPLICATION WILL MEET YOUR REQUIREMENTS, ACHIEVE ANY INTENDED RESULTS, BE COMPATIBLE, OR WORK WITH ANY OTHER SOFTWARE, APPLICATIONS, SYSTEMS, OR SERVICES, OPERATE WITHOUT INTERRUPTION, MEET ANY PERFORMANCE OR RELIABILITY STANDARDS, OR BE ERROR-FREE, OR THAT ANY ERRORS OR DEFECTS CAN OR WILL BE CORRECTED.
Volee is not responsible for users’ and others’ actions or conduct, whether on or off the Application, and Volee does not guarantee the accuracy, integrity, appropriateness, or quality, of any content that users and others share on the Application (including offensive, inappropriate, obscene, unlawful, and other objectionable content). You acknowledge that Volee has no obligation to pre-screen, monitor, review, VERIFY, or edit any content posted by You or other users on the Application. Volee does not conduct any background checks, identity verification, skill verification, safety screenings, or continuous monitoring of users and does not guarantee the safety, behavior, identity, age, or qualifications of any user.
SOME JURISDICTIONS DO NOT ALLOW THE EXCLUSION OF OR LIMITATIONS ON IMPLIED WARRANTIES OR THE LIMITATIONS ON THE APPLICABLE STATUTORY RIGHTS OF A CONSUMER, SO SOME OR ALL OF THE ABOVE EXCLUSIONS AND LIMITATIONS MAY NOT APPLY TO YOU.
\t•\tLimitation of Liability. TO THE FULLEST EXTENT PERMITTED BY APPLICABLE LAW, IN NO EVENT WILL VOLEE BE LIABLE UNDER THIS AGREEMENT OR HAVE ANY LIABILITY ARISING FROM OR RELATED TO YOUR USE OF OR INABILITY TO USE THE APPLICATION FOR PERSONAL INJURY, PROPERTY DAMAGE, LOST PROFITS, COST OF SUBSTITUTE GOODS OR SERVICES, LOSS OF DATA, LOSS OF GOODWILL, BUSINESS INTERRUPTION, COMPUTER FAILURE OR MALFUNCTION, OR ANY OTHER CONSEQUENTIAL, INCIDENTAL, INDIRECT, EXEMPLARY, SPECIAL, OR PUNITIVE DAMAGES WHETHER ARISING OUT OF BREACH OF CONTRACT, TORT (INCLUDING NEGLIGENCE), OR OTHERWISE, REGARDLESS OF WHETHER SUCH DAMAGE WAS FORESEEABLE AND WHETHER VOLEE HAS BEEN ADVISED OF THE POSSIBILITY OF SUCH DAMAGES.
IN NO EVENT WILL VOLEE’S COLLECTIVE AGGREGATE LIABILITY UNDER OR IN CONNECTION WITH THIS AGREEMENT OR ITS SUBJECT MATTER, UNDER ANY LEGAL OR EQUITABLE THEORY, INCLUDING BREACH OF CONTRACT, TORT (INCLUDING NEGLIGENCE), STRICT LIABILITY, AND OTHERWISE, IN THE AGGREGATE EXCEED THE GREATER OF $100 OR THE AMOUNT ACTUALLY PAID BY YOU TO VOLEE DURING THE TWELVE (12) MONTHS PRIOR TO THE EVENT GIVING RISE TO ANY CLAIM REGARDLESS OF WHETHER SUCH DAMAGES WERE FORESEEABLE OR VOLEE WAS ADVISED OF THE POSSIBILITY OF SUCH DAMAGES.
SOME JURISDICTIONS DO NOT ALLOW CERTAIN LIMITATIONS OF LIABILITY, SO SOME OR ALL OF THE ABOVE LIMITATIONS OF LIABILITY MAY NOT APPLY TO YOU.
\t•\tIndemnification. You agree to indemnify, defend, and hold harmless Volee and its officers, directors, employees, agents, affiliates, successors, and assigns from and against any and all losses, damages, liabilities, deficiencies, claims, actions, judgments, settlements, interest, awards, penalties, fines, costs, or expenses of whatever kind, including attorneys’ fees, arising from or relating to (a) Your use or misuse of the Application or your breach of this Agreement or (b)Your Content, Personal Information, Feedback, or any other information or materials You provide to Volee.
\t•\tExport Regulation. The Application may be subject to U.S. export control laws, including the Export Control Reform Act and its associated regulations. You shall not, directly or indirectly, export, re-export, or release the Application to, or make the Application accessible from, any jurisdiction or country to which export, re-export, or release is prohibited by law, rule, or regulation. You shall comply with all applicable federal laws, regulations, and rules, and complete all required undertakings (including obtaining any necessary export license or other governmental approval), prior to exporting, re-exporting, releasing, or otherwise making the Application available outside the United States.
\t•\tInformal Resolution Process. If You have a dispute relating to or arising out of this Agreement or the Application, You must first try and resolve it with Volee amicably (“Informal Resolution Process”). You must initiate an Informal Resolution Process by notifying Volee. Volee will have 60 days to respond. If the dispute has not been resolved after the response time has expired, or within 30 days after a response has been issued by Volee, whichever is earlier, You may then initiate a legal action against Volee. Engaging in this informal dispute resolution process is a requirement that must be completed before You initiate any legal action. You agree that You will make a good-faith effort to resolve the dispute amicably before initiating any legal action against Volee. The statute of limitations shall be tolled while the parties engage in the Informal Resolution Process.
\t•\tArbitration. At Volee’s sole discretion, it may require You to submit any dispute, claim, or controversy arising from use of the Application or this Agreement, including disputes arising from or concerning their interpretation, violation, invalidity, non-performance, or termination, to final and binding arbitration under the Rules of Arbitration of the American Arbitration Association applying Illinois law. IF VOLEE REQUIRES YOU TO SUBMIT TO FINAL AND BINDING ARBITRATION, THEN YOU UNDERSTAND AND AGREE THAT YOU ARE WAIVING THE RIGHT TO A JURY TRIAL AND THE RIGHT TO PARTICIPATE IN COURT PROCEEDINGS IN SUCH INSTANCE, EXCEPT AS EXPRESSLY PROVIDED BY LAW.
\t•\tGoverning Law. This Agreement is governed by and construed in accordance with the internal laws of the State of Illinois without giving effect to any choice or conflict of law provision or rule. Any legal suit, action, or proceeding arising out of or related to this Agreement or the Application shall be instituted exclusively in the federal courts of the United States or the courts of the State of Illinois in each case located in the City of Chicago and Cook County. You waive any and all objections to the exercise of jurisdiction over You by such courts and to venue in such courts.
\t•\tClass Action Waiver. ANY ARBITRATION OR LITIGATION OF A CLAIM WILL BE ON AN INDIVIDUAL BASIS. YOU UNDERSTAND AND AGREE THAT YOU ARE WAIVING THE RIGHT TO PARTICIPATE AS A CLASS REPRESENTATIVE OR AS A MEMBER IN A CLASS ACTION, COLLECTIVE ACTION, REPRESENTATIVE ACTION, MASS ACTION, CONSOLIDATING PROCEEDING, MASS ARBITRATION, OR SIMILAR PROCEEDING, EXCEPT WHERE SUCH WAIVER IS PROHIBITED BY LAW OR DEEMED BY A COURT OF LAW TO BE AGAINST PUBLIC POLICY.
\t•\tReporting Claims of Copyright Infringement; Counter Notification Procedures.
\t•\tReporting Claims of Copyright Infringement. If You believe any materials accessible on or from the Application infringe Your copyright, You may request removal of those materials (or access to them) from the Application by submitting written notification to Volee’s Copyright Agent designated below. In accordance with the Online Copyright Infringement Liability Limitation Act of the Digital Millennium Copyright Act (17 U.S.C. § 512) (“DMCA”), the written notice (the “DMCA Notice”) must include substantially the following:
\t•\tYour physical or electronic signature.
\t•\tIdentification of the copyrighted work You believe to have been infringed or, if the claim involves multiple works on the Application, a representative list of such works.
\t•\tIdentification of the material You believe to be infringing in a sufficiently precise manner to allow Volee to locate that material.
\t•\tAdequate information by which Volee can contact You (including Your name, postal address, telephone number, and, if available, email address).
\t•\tA statement that You have a good-faith belief that use of the copyrighted material is not authorized by the copyright owner, its agent, or the law.
\t•\tA statement that the information in the written notice is accurate.
\t•\tA statement, under penalty of perjury, that You are authorized to act on behalf of the copyright owner.
If You fail to comply with all of the requirements of Section 512(c)(3) of the DMCA, Your DMCA Notice may not be effective. Please be aware that if You knowingly materially misrepresent that material or activity on the Application is infringing your copyright, You may be held liable for damages (including costs and attorneys’ fees) under Section 512(f) of the DMCA.
Volee’s designated Copyright Agent to receive DMCA Notices is: Tara Brown, Volee, LLC, 1837 Bobolink Ln, Charlotte, NC 28226, 563-419-6818, fersctennispro@gmail.com.
\t•\tCounter Notification Procedures. If You believe that material You posted on the Application was removed or access to it was disabled by mistake or misidentification, You may file a counter notification with Volee (a “Counter Notice”) by submitting written notification to Volee’s Copyright Agent designated above. Pursuant to the DMCA, the Counter Notice must include substantially the following:
\t•\tYour physical or electronic signature.
\t•\tAn identification of the material that has been removed or to which access has been disabled and the location at which the material appeared before it was removed or access disabled.
\t•\tAdequate information by which Volee can contact You (including Your name, postal address, telephone number, and, if available, email address).
\t•\tA statement under penalty of perjury by You that You have a good-faith belief that the material identified above was removed or disabled as a result of a mistake or misidentification of the material to be removed or disabled.
\t•\tA statement that You will consent to the jurisdiction of the Federal District Court for the judicial district in which your address is located (or if You reside outside the United States for any judicial district in which the Application may be found) and that You will accept service from the person (or an agent of that person) who provided the Application with the complaint at issue.
The DMCA allows Volee to restore the removed content if the party filing the original DMCA Notice does not file a court action against You within ten (10) business days of receiving the copy of your Counter Notice.
Please be aware that if You knowingly materially misrepresent that material or activity on the Application was removed or disabled by mistake or misidentification, You may be held liable for damages (including costs and attorneys’ fees) under Section 512(f) of the DMCA.
\t•\tRepeat Infringers. It is Volee’s policy in appropriate circumstances to disable and/or terminate the accounts of users who are repeat infringers.
\t•\tLimitation of Time to File Claims. ANY CAUSE OF ACTION OR CLAIM YOU MAY HAVE ARISING OUT OF OR RELATING TO THIS AGREEMENT OR THE APPLICATION MUST BE COMMENCED WITHIN ONE (1) YEAR AFTER THE CAUSE OF ACTION ACCRUES, OTHERWISE SUCH CAUSE OF ACTION OR CLAIM IS PERMANENTLY BARRED.
\t•\tSurviving Terms. The provisions set forth in the following Sections, and any other right or obligations in this Agreement that, by its nature, should survive termination or expiration of this Agreement, will survive any expiration or termination of this Agreement: 8 (Intellectual Property); 12 (Term and Termination); 13 (Disclaimer of Warranties); 14 (Limitation of Liability); 15 (Indemnification); 17 (Informal Resolution Process); 18 (Arbitration); 19 (Governing Law); 20 (Class Action Waiver); 21 (Reporting Claims of Copyright Infringement; Counter Notification Procedures); 22 (Limitation of Time to File Claims); 23 (Surviving Terms); 24 (Severability); 25 (Entire Agreement); 26 (Waiver); and 27 (Comments and Concerns).
\t•\tSeverability. If any provision of this Agreement is illegal or unenforceable under applicable law, the remainder of the provision will be amended to achieve as closely as possible the effect of the original term and all other provisions of this Agreement will continue in full force and effect.
\t•\tEntire Agreement. This Agreement and the Privacy Policy constitute the entire agreement between You and Volee with respect to the Application and supersede all prior or contemporaneous understandings and agreements, whether written or oral, with respect to the Application.
\t•\tWaiver. No failure to exercise, and no delay in exercising, on the part of either party, any right or any power hereunder shall operate as a waiver thereof, nor shall any single or partial exercise of any right or power hereunder preclude further exercise of that or any other right hereunder. In the event of a conflict between this Agreement and any applicable purchase or other terms, the terms of this Agreement shall govern.
\t•\tComments and Concerns. This Application is operated by Volee, LLC. All notices of copyright infringement claims should be sent to Volee’s Copyright Agent designated above in the manner and by the means set out in Section 21. All other notices, feedback, comments, requests for technical support, and other communications relating to the Application should be directed to: team@voleeapp.com.
"""

    /// Volee Privacy Policy.
    /// Source: docs/legal/privacy-policy.md (Volee, LLC).
    static let privacyPolicy: String = """
Privacy Policy

This Privacy Policy describes the policies and procedures of Volee, LLC ("Volee," "we," "our," or "us") on the collection, use, and disclosure of your information when you use the Volee Application (the "Services") and tells you about your privacy rights and how the law protects you.

We use your personal information to provide and improve the Services. By using the Services, you agree to the collection and use of information in accordance with this Privacy Policy. Volee is committed to safeguarding the privacy of our users. We do not sell or share your personal information with third parties for advertising. This Privacy Policy outlines how we collect, use, and protect the information you provide to us.

INFORMATION WE COLLECT

We collect only the information necessary to provide and improve the Services:

• Account information: name, email address, username, date of birth, gender, and the city/state you choose during onboarding.
• Approximate location: city plus general coordinates (accuracy within a few hundred meters) so you can see and be seen by players near you. We do not collect precise GPS. You can disable location entirely in iOS Settings without losing access to your account.
• Profile content: avatar photo (if you upload one), bio, and answers to optional profile prompts.
• Match data: scheduled matches, scores you report, and the resulting ladder rating.
• Messages: direct messages you send to other players are stored on our servers so the recipient can read them.
• Subscription status: if you subscribe to a paid plan, Apple sends us confirmation that your subscription is active or has lapsed. We do not see or store your payment card details — billing is handled entirely by Apple.
• Diagnostics: anonymous crash logs to help us fix bugs.

HOW WE USE YOUR INFORMATION

The information we collect is used solely to provide the Services, including:

• Matchmaking, scheduling, and score tracking.
• Computing your ladder rating and surfacing nearby opponents.
• Enabling communications between users (challenges, direct messages, score confirmations).
• Account management and customer support.
• Sending you transactional notifications (challenge received, score confirmed, etc.) — you can disable these in iOS Settings → Notifications.
• Complying with legal obligations and enforcing our Terms of Service.

We do not sell or share your personal information with external parties for marketing or advertising.

DISCLOSURE OF YOUR INFORMATION

Volee does not share user data with third parties for marketing, promotional, or advertising purposes. We may disclose personal information only in these limited circumstances:

• With your explicit consent.
• To enforce our Terms of Service.
• To affiliated entities controlled by or under common control with Volee, for purposes consistent with this Policy.
• In response to subpoenas, court orders, or legal processes, or to establish or defend legal claims.
• When necessary to investigate or prevent illegal activity, suspected fraud, threats to physical safety, or violations of Volee's Terms of Service.
• In the event Volee is acquired by or merged with another company, in which case the acquiring entity will be bound by the terms of this Policy.

We may share aggregated, non-identifiable information (e.g., total users in a city) without further notice.

SECURITY OF DATA

Personal information we collect is stored on secure servers hosted by Supabase Inc., a third-party infrastructure provider. We use physical, contractual, and managerial safeguards to protect your information. No method of transmission or storage is 100% secure, but we follow industry-standard practices to protect your data.

CHILDREN'S PRIVACY

The Services are intended for users age 13 and older. Users under 18 must use the Services under parental supervision and with parental consent, and their accounts are typically set up and managed by a parent or guardian via Volee's Family Plan.

We do not knowingly collect personal information from children under 13. If we learn that we have collected information from a child under 13, we will delete it promptly.

Volee enforces strict separation between users under 18 and users 18 and over across all ladder, discovery, search, and messaging features. Adult users cannot view, search for, message, or challenge users under 18, and vice versa.

If you are a parent or guardian and believe that a child under 13 has provided us with personal information, please contact us at team@voleeapp.com and we will delete it.

INTERNATIONAL DATA

The Services are intended for use by U.S. residents. Personal information you provide to us will be maintained and processed on servers located in the United States. If you access the Services from outside the United States, you consent to having your information transferred to and processed in the United States.

DATA RETENTION

We retain your personal information only as long as necessary to provide the Services or as required by law. You can delete your account at any time from Settings → Account → Delete Account. Account deletion is permanent and cascades to your profile, matches, messages, friendships, and family roster.

If you cancel your subscription, that is managed separately by Apple via iOS Settings → Apple ID → Subscriptions.

We will retain certain information (for example, anonymized match results and audit logs) as necessary to comply with legal obligations, resolve disputes, and enforce our agreements.

YOUR PRIVACY RIGHTS

Depending on where you live (including California, Colorado, Connecticut, Utah, Virginia, Texas, and the European Economic Area), you may have the right to:

• Request a copy of the personal information we hold about you.
• Request correction or deletion of your personal information.
• Opt out of the sale or sharing of your personal information. (Note: we do not sell or share your personal information.)
• Withdraw consent you previously gave.

To exercise any of these rights, contact us at team@voleeapp.com. We will respond within 45 days. California residents may designate an authorized agent to make a request on their behalf.

THIRD PARTIES

The Services may contain links to websites or services operated by third parties (for example, the Apple App Store for subscription management). We have no control over those services and their privacy policies may differ from ours. Review their policies before disclosing your information to them.

POLICY CHANGES

We may update this Policy from time to time. Material changes will be announced via in-app notice or email. Your continued use of the Services after a change becomes effective constitutes acceptance of the updated Policy.

CONTACT US

If you have questions or concerns about your data, please contact us at:

team@voleeapp.com

Volee, LLC
1837 Bobolink Ln
Charlotte, NC 28226
"""
}
