import React from 'react';
import Button from '../Button';
import Icon from '../../AppIcon';
import MembershipWalletCard from '../MembershipWalletCard';
import { to12h } from './panelFormat';

// Moved verbatim out of BookingActionModal.jsx (CMD-216 split). `ctx` is the modal's scope.
const PaymentTab = ({ ctx }) => {
  const { booking, canPay, isLocked, isPanel, membership, previousDueBookings, relatedBookings, selectedPreviousDueIds, setSelectedPreviousDueIds, setShowPaymentModal, treatments, variant } = ctx;
  return (() => {
              const selectedPreviousDue = previousDueBookings.filter(pb => selectedPreviousDueIds.has(pb.bookingId));
              const previousDueTotal = selectedPreviousDue.reduce((sum, pb) => sum + Number(pb.amountDue || 0), 0);
              // Related same-session treatments (discounted together via the Discount tab)
              // are bundled into payment automatically — no opt-in checkboxes, since they
              // were already grouped as one action.
              const relatedRemaining = (rb) => Math.max(Number(rb.base_amount || 0) - Number(rb.discount_amount || 0), 0);
              const relatedBookingsTotal = relatedBookings.reduce((sum, rb) => sum + relatedRemaining(rb), 0);
              const combinedTotal = (booking.finalAmount || 0) + relatedBookingsTotal + previousDueTotal;
              const selectedCount = relatedBookings.length + selectedPreviousDueIds.size;
              const paidThisVisit = (booking.payments || [])
                .filter(p => p.paymentMode === 'Membership')
                .reduce((s, p) => s + p.amount, 0);

              return (
              <div className="space-y-4 sm:space-y-6">
                <h3 className="font-heading font-heading-medium text-sm sm:text-base text-text-primary">
                  Payment Status
                </h3>

                <MembershipWalletCard membership={membership} paidThisVisit={paidThisVisit} />

                {/* Current booking */}
                <div className="bg-background rounded-spa p-3 sm:p-4 space-y-2">
                  {(previousDueBookings.length > 0 || relatedBookings.length > 0) && (
                    <div className="flex items-center gap-2 mb-1">
                      <Icon name="CheckSquare" size={14} className="text-primary" />
                      <span className="font-body font-body-medium text-xs text-text-primary">{booking.treatment}</span>
                    </div>
                  )}
                  <div className="flex items-center justify-between">
                    <span className="font-body font-body-normal text-xs text-text-secondary">Base Amount</span>
                    <span className="font-data text-sm text-text-primary">NPR {booking.baseAmount?.toLocaleString('en-IN') || '—'}</span>
                  </div>
                  {booking.discountAmount > 0 && (
                    <div className="flex items-center justify-between">
                      <span className="font-body font-body-normal text-xs text-text-secondary">Discount</span>
                      <span className="font-data text-sm text-error">- NPR {booking.discountAmount?.toLocaleString('en-IN')} ({booking.baseAmount > 0 ? Math.round((booking.discountAmount / booking.baseAmount) * 100) : 0}%)</span>
                    </div>
                  )}
                  <div className="flex items-center justify-between border-t border-border pt-2">
                    <span className="font-body font-body-medium text-xs text-text-primary">{(previousDueBookings.length > 0 || relatedBookings.length > 0) ? 'Subtotal' : 'Final Amount'}</span>
                    <span className="font-data font-data-medium text-sm text-text-primary">NPR {booking.finalAmount?.toLocaleString('en-IN') || '—'}</span>
                  </div>
                  {booking.paymentStatus === 'partial' && (
                    <>
                      <div className="flex items-center justify-between">
                        <span className="font-body font-body-normal text-xs text-text-secondary">Already Paid</span>
                        <span className="font-data text-sm text-text-primary tabular-nums">- NPR {Number(booking.amountPaid || 0).toLocaleString('en-IN')}</span>
                      </div>
                      <div className="flex items-center justify-between border-t border-border pt-2">
                        <span className="font-body font-body-medium text-xs text-text-primary">Balance Due</span>
                        <span className="font-data font-data-medium text-sm text-warning">NPR {Number(booking.amountDue || 0).toLocaleString('en-IN')}</span>
                      </div>
                    </>
                  )}
                </div>

                {/* Related treatments — same-session bookings discounted together on the
                    Discount tab. Bundled into payment by default, no opt-in needed. */}
                {relatedBookings.length > 0 && (
                  <div className="space-y-2">
                    <label className="font-body font-body-medium text-xs text-text-secondary uppercase flex items-center gap-1.5">
                      <Icon name="Layers" size={13} />
                      Related treatments ({relatedBookings.length})
                    </label>
                    <div className="border border-border rounded-spa divide-y divide-border overflow-hidden">
                      {relatedBookings.map(rb => (
                        <div key={rb.id} className="flex items-center gap-3 px-3 py-2.5">
                          <div className="flex-1 min-w-0">
                            <div className="font-body text-sm text-text-primary">{rb.treatment?.name || 'Treatment'}</div>
                            <div className="font-caption text-xs text-text-secondary">
                              #{rb.booking_number} · {to12h(rb.start_time)}
                              {Number(rb.discount_amount) > 0 && ` · discount -NPR ${Number(rb.discount_amount).toLocaleString('en-IN')}`}
                            </div>
                          </div>
                          <span className="font-data text-sm text-text-primary shrink-0">NPR {relatedRemaining(rb).toLocaleString('en-IN')}</span>
                        </div>
                      ))}
                    </div>
                  </div>
                )}

                {/* Pending bookings aren't payable yet — guide staff to confirm/complete first */}
                {!canPay && booking.status === 'pending' && booking.paymentStatus !== 'paid' && !isLocked && (
                  <div className="flex items-start space-x-2 px-3 py-2.5 rounded-spa bg-warning/5 border border-warning/20">
                    <Icon name="Info" size={14} className="text-warning shrink-0 mt-0.5" />
                    <span className="font-body font-body-normal text-xs sm:text-sm text-warning">
                      Confirm or complete this booking before recording payment.
                    </span>
                  </div>
                )}

                {/* Previous due — this customer's outstanding balance from earlier visits,
                    bundled in by default so it's collected together with this booking */}
                {previousDueBookings.length > 0 && canPay && (
                  <div className="space-y-2">
                    <label className="font-body font-body-medium text-xs text-warning uppercase flex items-center gap-1.5">
                      <Icon name="AlertCircle" size={13} />
                      Previous due for {booking.customerName}
                    </label>
                    <div className="border border-warning/20 rounded-spa divide-y divide-border overflow-hidden">
                      {previousDueBookings.map(pb => {
                        const isChecked = selectedPreviousDueIds.has(pb.bookingId);
                        return (
                          <label key={pb.bookingId} className={`flex items-center gap-3 px-3 py-2.5 cursor-pointer hover:bg-background/50 ${isChecked ? 'bg-warning/5' : ''}`}>
                            <input
                              type="checkbox"
                              checked={isChecked}
                              onChange={(e) => {
                                setSelectedPreviousDueIds(prev => {
                                  const next = new Set(prev);
                                  if (e.target.checked) next.add(pb.bookingId);
                                  else next.delete(pb.bookingId);
                                  return next;
                                });
                              }}
                              className="text-primary focus:ring-primary w-4 h-4 rounded-sm"
                            />
                            <div className="flex-1 min-w-0">
                              <div className="font-body text-sm text-text-primary">{pb.treatmentName}</div>
                              <div className="font-caption text-xs text-text-secondary">
                                #{pb.bookingNumber} · {isPanel && pb.date && !Number.isNaN(new Date(`${pb.date}T00:00:00`).getTime()) ? new Date(`${pb.date}T00:00:00`).toLocaleDateString('en-GB', { day: 'numeric', month: 'short' }) : pb.date}
                              </div>
                            </div>
                            <span className="font-data text-sm text-warning shrink-0">NPR {Number(pb.amountDue).toLocaleString('en-IN')}</span>
                          </label>
                        );
                      })}
                    </div>
                  </div>
                )}

                {/* Grand total */}
                {selectedCount > 0 && (
                  <div className="bg-primary/5 border border-primary/20 rounded-spa p-3">
                    <div className="flex items-center justify-between">
                      <span className="font-body font-body-medium text-sm text-text-primary">
                        Grand Total ({1 + selectedCount} treatments)
                      </span>
                      <span className="font-data font-data-medium text-base text-primary">
                        NPR {combinedTotal.toLocaleString('en-IN')}
                      </span>
                    </div>
                  </div>
                )}

                {/* Payment status */}
                <div className="flex items-center justify-between px-1">
                  <span className="font-body font-body-normal text-xs text-text-secondary">Status</span>
                  <span className={`font-body font-body-medium text-sm ${booking.paymentStatus === 'paid' ? 'text-success' : booking.paymentStatus === 'partial' ? 'text-warning' : 'text-warning'}`}>
                    {booking.paymentStatus === 'paid' ? 'Paid' : booking.paymentStatus === 'partial' ? 'Partial' : 'Unpaid'}
                  </span>
                </div>

                {canPay && (
                  <Button
                    variant="primary"
                    onClick={() => setShowPaymentModal(true)}
                    iconName="CreditCard"
                    iconPosition="left"
                    className="w-full sm:w-auto min-h-touch"
                  >
                    {selectedCount > 0 ? `Pay ${1 + selectedCount} Treatments` : 'Record Payment'}
                  </Button>
                )}
                {booking.paymentStatus === 'paid' && (
                  <div className="flex items-center space-x-2 px-3 py-2.5 rounded-spa bg-success/10 border border-success/20">
                    <Icon name="CheckCircle" size={14} className="text-success shrink-0" />
                    <span className="font-body font-body-normal text-xs sm:text-sm text-success">Payment has been recorded.</span>
                  </div>
                )}
              </div>
              );
  })();
};

export default PaymentTab;
